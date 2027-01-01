#include "extension.h"
#include <inetchannel.h>
#include <tier1/bitbuf.h>
#include <opus/opus.h>

#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <unistd.h>

#include <cstdio>
#include <cstring>
#include <cstdint>
#include <cmath>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <mutex>
#include <thread>
#include <vector>
#include <deque>
#include <string>
#include <algorithm>

static constexpr int VOICE_SAMPLE_RATE = 24000;
static constexpr int VOICE_FRAME_SAMPLES = 480; // 20 ms at 24 kHz
static constexpr int MAX_VOICE_CLIENTS = 66;
static constexpr int SVC_VOICEDATA_MSG_ID = 15;
static constexpr int NETMSG_TYPE_BITS = 6;

static constexpr int NUM_VOL_BUCKETS = 4; // 1=25%, 2=50%, 3=75%, 4=100%
static const float g_fBucketScale[NUM_VOL_BUCKETS] = { 0.25f, 0.50f, 0.75f, 1.00f };

static OpusEncoder *g_pOpusEnc[NUM_VOL_BUCKETS] = { nullptr, nullptr, nullptr, nullptr };
static bool g_bClientMuted[MAX_VOICE_CLIENTS];
static int g_iClientVolBucket[MAX_VOICE_CLIENTS]; // 0..3 -> 25%..100%
static bool g_bClientStalled[MAX_VOICE_CLIENTS];
static float g_fGlobalGain = 0.25f;
static uint16_t g_u16OpusSeq = 0;
static int g_iCustomSenderSlot = -1; // 0-indexed client slot (e.g. SourceTV), -1 = auto

// File playback buffer (for .wav) & progressive streaming handle (for .pcm of ANY length!)
static std::vector<int16_t> g_FilePCM;
static size_t g_nFileCursor = 0;
static bool g_bFilePlaying = false;
static bool g_bFileLoop = false;

static FILE *g_pStreamFp = nullptr;
static bool g_bStreamPlaying = false;
static int g_iStreamEofTicks = 0; // 200 ticks * 20ms = 4 seconds of EOF before auto-stop

// Optional local UDP PCM stream (127.0.0.1:port, raw s16le 24kHz mono)
static int g_iUdpSocket = -1;
static std::deque<int16_t> g_UdpPCM;
static bool g_bUdpActive = false;

// 20ms pacing clock
static std::chrono::steady_clock::time_point g_LastFrameTime;
static double g_dAccumMs = 0.0;

// IEEE 802.3 CRC32 table for Steam Voice OPUS_PLC packets
static uint32_t g_Crc32Table[256];
static bool g_bCrcInit = false;

static void InitCrc32Table()
{
	if (g_bCrcInit)
		return;
	for (uint32_t i = 0; i < 256; i++)
	{
		uint32_t c = i;
		for (int k = 0; k < 8; k++)
			c = (c & 1) ? (0xEDB88320u ^ (c >> 1)) : (c >> 1);
		g_Crc32Table[i] = c;
	}
	g_bCrcInit = true;
}

static uint32_t ComputeCrc32(const uint8_t *data, size_t len)
{
	uint32_t crc = 0xFFFFFFFFu;
	for (size_t i = 0; i < len; i++)
		crc = g_Crc32Table[(crc ^ data[i]) & 0xFFu] ^ (crc >> 8);
	return crc ^ 0xFFFFFFFFu;
}

// Header-only little-endian bit writer (zero tier1 link dependency)
struct MiniBitWriter
{
	uint8_t *buf;
	int capBytes;
	int bitPos;

	void Init(uint8_t *p, int bytes)
	{
		buf = p;
		capBytes = bytes;
		bitPos = 0;
		std::memset(buf, 0, bytes);
	}

	void WriteUBits(uint32_t val, int numBits)
	{
		for (int i = 0; i < numBits; i++)
		{
			if ((bitPos >> 3) >= capBytes)
				return;
			if ((val >> i) & 1u)
				buf[bitPos >> 3] |= static_cast<uint8_t>(1u << (bitPos & 7));
			bitPos++;
		}
	}

	void WriteBytes(const uint8_t *src, int len)
	{
		for (int i = 0; i < len; i++)
			WriteUBits(src[i], 8);
	}
};

static bool LoadAudioTo24kMono(const char *fullPath, std::vector<int16_t> &outPCM)
{
	outPCM.clear();
	FILE *fp = std::fopen(fullPath, "rb");
	if (!fp)
		return false;

	std::fseek(fp, 0, SEEK_END);
	long fileSize = std::ftell(fp);
	std::fseek(fp, 0, SEEK_SET);
	if (fileSize <= 0 || fileSize > 64 * 1024 * 1024) // 64 MB safety cap
	{
		std::fclose(fp);
		return false;
	}

	std::vector<uint8_t> raw(static_cast<size_t>(fileSize));
	if (std::fread(raw.data(), 1, raw.size(), fp) != raw.size())
	{
		std::fclose(fp);
		return false;
	}
	std::fclose(fp);

	// Check for RIFF/WAVE header; otherwise treat as raw 24kHz mono s16le PCM
	int srcRate = VOICE_SAMPLE_RATE;
	int channels = 1;
	int bitsPerSample = 16;
	size_t dataOffset = 0;
	size_t dataSize = raw.size();

	if (raw.size() >= 44 && std::memcmp(raw.data(), "RIFF", 4) == 0 && std::memcmp(raw.data() + 8, "WAVE", 4) == 0)
	{
		size_t pos = 12;
		bool foundFmt = false;
		bool foundData = false;
		while (pos + 8 <= raw.size())
		{
			uint32_t chunkSize = 0;
			std::memcpy(&chunkSize, raw.data() + pos + 4, 4);
			if (std::memcmp(raw.data() + pos, "fmt ", 4) == 0 && pos + 24 <= raw.size())
			{
				uint16_t audioFmt = 0, ch = 1, bps = 16;
				uint32_t sr = VOICE_SAMPLE_RATE;
				std::memcpy(&audioFmt, raw.data() + pos + 8, 2);
				std::memcpy(&ch, raw.data() + pos + 10, 2);
				std::memcpy(&sr, raw.data() + pos + 12, 4);
				std::memcpy(&bps, raw.data() + pos + 22, 2);
				if (audioFmt != 1 || bps != 16 || (ch != 1 && ch != 2) || sr < 8000 || sr > 96000)
					return false;
				srcRate = static_cast<int>(sr);
				channels = static_cast<int>(ch);
				bitsPerSample = static_cast<int>(bps);
				foundFmt = true;
			}
			else if (std::memcmp(raw.data() + pos, "data", 4) == 0)
			{
				dataOffset = pos + 8;
				dataSize = std::min<size_t>(chunkSize, raw.size() - dataOffset);
				foundData = true;
				break;
			}
			pos += 8 + chunkSize + (chunkSize & 1);
		}
		if (!foundFmt || !foundData || bitsPerSample != 16)
			return false;
	}

	const size_t bytesPerFrame = static_cast<size_t>(channels) * 2;
	const size_t srcFrames = dataSize / bytesPerFrame;
	if (srcFrames == 0)
		return false;

	// Downmix to mono
	std::vector<int16_t> mono(srcFrames);
	const int16_t *samples = reinterpret_cast<const int16_t *>(raw.data() + dataOffset);
	if (channels == 1)
	{
		std::memcpy(mono.data(), samples, srcFrames * sizeof(int16_t));
	}
	else
	{
		for (size_t i = 0; i < srcFrames; i++)
		{
			int32_t mixed = (static_cast<int32_t>(samples[i * 2]) + static_cast<int32_t>(samples[i * 2 + 1])) / 2;
			mono[i] = static_cast<int16_t>(mixed);
		}
	}

	// Linear resample to 24 kHz if needed
	if (srcRate == VOICE_SAMPLE_RATE)
	{
		outPCM.swap(mono);
	}
	else
	{
		const double ratio = static_cast<double>(srcRate) / static_cast<double>(VOICE_SAMPLE_RATE);
		const size_t dstFrames = static_cast<size_t>(static_cast<double>(srcFrames) / ratio);
		outPCM.resize(dstFrames);
		for (size_t i = 0; i < dstFrames; i++)
		{
			double srcIdx = static_cast<double>(i) * ratio;
			size_t idx0 = static_cast<size_t>(srcIdx);
			size_t idx1 = std::min(idx0 + 1, srcFrames - 1);
			double frac = srcIdx - static_cast<double>(idx0);
			double val = static_cast<double>(mono[idx0]) * (1.0 - frac) + static_cast<double>(mono[idx1]) * frac;
			if (val > 32767.0) val = 32767.0;
			if (val < -32768.0) val = -32768.0;
			outPCM[i] = static_cast<int16_t>(val);
		}
	}
	return !outPCM.empty();
}

static void CloseUdpSocket()
{
	if (g_iUdpSocket >= 0)
	{
		::close(g_iUdpSocket);
		g_iUdpSocket = -1;
	}
	g_bUdpActive = false;
	g_UdpPCM.clear();
}

static void PollUdpSocket()
{
	if (!g_bUdpActive || g_iUdpSocket < 0)
		return;

	int16_t pkt[2048];
	for (int iter = 0; iter < 8; iter++)
	{
		ssize_t n = ::recv(g_iUdpSocket, pkt, sizeof(pkt), 0);
		if (n <= 0)
			break;
		size_t samples = static_cast<size_t>(n) / sizeof(int16_t);
		// Cap buffer at ~1 second to stay ultra-low-latency
		if (g_UdpPCM.size() + samples > VOICE_SAMPLE_RATE)
		{
			size_t drop = (g_UdpPCM.size() + samples) - VOICE_SAMPLE_RATE;
			if (drop >= g_UdpPCM.size())
				g_UdpPCM.clear();
			else
				g_UdpPCM.erase(g_UdpPCM.begin(), g_UdpPCM.begin() + drop);
		}
		for (size_t i = 0; i < samples; i++)
			g_UdpPCM.push_back(pkt[i]);
	}
}

static void SendOpusResetPacket(INetChannel *pChan, uint32_t fromSlot)
{
	// Steam Voice OPUS_PLC reset packet (opusLen = 0) flushes client jitter buffer cleanly after Alt-Tab
	uint8_t steamVoice[32];
	size_t svPos = 0;

	uint64_t virtualSteamId = 76561197960265729ULL;
	std::memcpy(steamVoice + svPos, &virtualSteamId, 8); svPos += 8;

	steamVoice[svPos++] = 0x0B;
	uint16_t sr = static_cast<uint16_t>(VOICE_SAMPLE_RATE);
	std::memcpy(steamVoice + svPos, &sr, 2); svPos += 2;

	steamVoice[svPos++] = 0x06;
	uint16_t sectionLen = 2;
	std::memcpy(steamVoice + svPos, &sectionLen, 2); svPos += 2;

	uint16_t zeroLen = 0;
	std::memcpy(steamVoice + svPos, &zeroLen, 2); svPos += 2;

	uint32_t crc = ComputeCrc32(steamVoice, svPos);
	std::memcpy(steamVoice + svPos, &crc, 4); svPos += 4;

	alignas(4) uint8_t netBuf[64];
	MiniBitWriter bw;
	bw.Init(netBuf, sizeof(netBuf));
	bw.WriteUBits(SVC_VOICEDATA_MSG_ID, NETMSG_TYPE_BITS);
	bw.WriteUBits(fromSlot, 8);
	bw.WriteUBits(0, 8);
	bw.WriteUBits(static_cast<uint32_t>(svPos * 8), 16);
	bw.WriteBytes(steamVoice, static_cast<int>(svPos));

	alignas(bf_write) uint8_t msgStorage[sizeof(bf_write)];
	std::memset(msgStorage, 0, sizeof(msgStorage));
	bf_write &msg = *reinterpret_cast<bf_write *>(msgStorage);
	msg.m_pData = reinterpret_cast<uint32 *>(netBuf);
	msg.m_nDataBytes = sizeof(netBuf);
	msg.m_nDataBits = sizeof(netBuf) * 8;
	msg.m_iCurBit = bw.bitPos;
	pChan->SendData(msg, false);
}

struct OpusEncodeJob
{
	int16_t pcm[VOICE_FRAME_SAMPLES];
	uint8_t bucketMask;
	float globalGain;
	uint32_t fromSlot;
	uint16_t seq;
};

struct EncodedVoiceBatch
{
	bool hasBucket[NUM_VOL_BUCKETS];
	alignas(4) uint8_t netBuf[NUM_VOL_BUCKETS][384];
	int bitPos[NUM_VOL_BUCKETS];
};

static std::thread g_OpusThread;
static std::atomic<bool> g_bOpusWorkerRunning(false);
static std::atomic<bool> g_bOpusResetPending(false);
static std::mutex g_OpusInMutex;
static std::condition_variable g_OpusInCV;
static std::deque<OpusEncodeJob> g_OpusInQueue;
static std::mutex g_OpusOutMutex;
static std::deque<EncodedVoiceBatch> g_OpusOutQueue;

static void OpusWorkerLoop()
{
	while (g_bOpusWorkerRunning.load(std::memory_order_relaxed))
	{
		OpusEncodeJob job;
		bool hasJob = false;

		{
			std::unique_lock<std::mutex> lock(g_OpusInMutex);
			if (g_OpusInQueue.empty())
				g_OpusInCV.wait_for(lock, std::chrono::milliseconds(15));

			if (!g_OpusInQueue.empty())
			{
				job = g_OpusInQueue.front();
				g_OpusInQueue.pop_front();
				hasJob = true;
			}
		}

		if (g_bOpusResetPending.exchange(false, std::memory_order_acq_rel))
		{
			for (int b = 0; b < NUM_VOL_BUCKETS; b++)
			{
				if (g_pOpusEnc[b])
					opus_encoder_ctl(g_pOpusEnc[b], OPUS_RESET_STATE);
			}
		}

		if (!hasJob)
			continue;

		EncodedVoiceBatch batch;
		std::memset(&batch, 0, sizeof(batch));
		bool anyEncoded = false;

		for (int b = 0; b < NUM_VOL_BUCKETS; b++)
		{
			if (((job.bucketMask & (1u << b)) == 0u) || !g_pOpusEnc[b])
				continue;

			int16_t scaled[VOICE_FRAME_SAMPLES];
			float gain = job.globalGain * g_fBucketScale[b];
			for (int i = 0; i < VOICE_FRAME_SAMPLES; i++)
			{
				float s = static_cast<float>(job.pcm[i]) * gain;
				if (s > 32767.0f) s = 32767.0f;
				if (s < -32768.0f) s = -32768.0f;
				scaled[i] = static_cast<int16_t>(s);
			}

			uint8_t opusBuf[256];
			int opusLen = opus_encode(g_pOpusEnc[b], scaled, VOICE_FRAME_SAMPLES, opusBuf, sizeof(opusBuf));
			if (opusLen <= 0)
				continue;

			uint8_t steamVoice[320];
			size_t svPos = 0;

			uint64_t virtualSteamId = 76561197960265729ULL;
			std::memcpy(steamVoice + svPos, &virtualSteamId, 8); svPos += 8;

			steamVoice[svPos++] = 0x0B;
			uint16_t sr = static_cast<uint16_t>(VOICE_SAMPLE_RATE);
			std::memcpy(steamVoice + svPos, &sr, 2); svPos += 2;

			steamVoice[svPos++] = 0x06;
			uint16_t sectionLen = static_cast<uint16_t>(4 + opusLen);
			std::memcpy(steamVoice + svPos, &sectionLen, 2); svPos += 2;

			uint16_t oLen = static_cast<uint16_t>(opusLen);
			std::memcpy(steamVoice + svPos, &oLen, 2); svPos += 2;

			std::memcpy(steamVoice + svPos, &job.seq, 2); svPos += 2;

			std::memcpy(steamVoice + svPos, opusBuf, static_cast<size_t>(opusLen));
			svPos += static_cast<size_t>(opusLen);

			uint32_t crc = ComputeCrc32(steamVoice, svPos);
			std::memcpy(steamVoice + svPos, &crc, 4); svPos += 4;

			MiniBitWriter bw;
			bw.Init(batch.netBuf[b], sizeof(batch.netBuf[b]));
			bw.WriteUBits(SVC_VOICEDATA_MSG_ID, NETMSG_TYPE_BITS);
			bw.WriteUBits(job.fromSlot, 8);
			bw.WriteUBits(0, 8);
			bw.WriteUBits(static_cast<uint32_t>(svPos * 8), 16);
			bw.WriteBytes(steamVoice, static_cast<int>(svPos));

			batch.hasBucket[b] = true;
			batch.bitPos[b] = bw.bitPos;
			anyEncoded = true;
		}

		if (anyEncoded)
		{
			std::lock_guard<std::mutex> outLock(g_OpusOutMutex);
			if (g_OpusOutQueue.size() >= 4)
				g_OpusOutQueue.pop_front();
			g_OpusOutQueue.push_back(batch);
		}
	}
}

static void FlushEncodedVoiceBatches()
{
	if (!g_pEngine)
		return;

	// Drain ready encoded batches cleanly without adding extra queue delay
	for (int iter = 0; iter < 2; iter++)
	{
		EncodedVoiceBatch batch;
		bool hasBatch = false;
		{
			std::lock_guard<std::mutex> outLock(g_OpusOutMutex);
			if (!g_OpusOutQueue.empty())
			{
				batch = g_OpusOutQueue.front();
				g_OpusOutQueue.pop_front();
				hasBatch = true;
			}
		}
		if (!hasBatch)
			break;

		int maxClients = playerhelpers->GetMaxClients();
		if (maxClients >= MAX_VOICE_CLIENTS)
			maxClients = MAX_VOICE_CLIENTS - 1;

		for (int b = 0; b < NUM_VOL_BUCKETS; b++)
		{
			if (!batch.hasBucket[b])
				continue;

			alignas(bf_write) uint8_t msgStorage[sizeof(bf_write)];
			std::memset(msgStorage, 0, sizeof(msgStorage));
			bf_write &msg = *reinterpret_cast<bf_write *>(msgStorage);
			msg.m_pData = reinterpret_cast<uint32 *>(batch.netBuf[b]);
			msg.m_nDataBytes = sizeof(batch.netBuf[b]);
			msg.m_nDataBits = sizeof(batch.netBuf[b]) * 8;
			msg.m_iCurBit = batch.bitPos[b];

			for (int client = 1; client <= maxClients; client++)
			{
				if (g_bClientMuted[client] || g_bClientStalled[client])
					continue;
				int cb = g_iClientVolBucket[client];
				if (cb < 0 || cb >= NUM_VOL_BUCKETS) cb = NUM_VOL_BUCKETS - 1;
				if (cb != b)
					continue;

				IGamePlayer *pPlayer = playerhelpers->GetGamePlayer(client);
				if (!pPlayer || !pPlayer->IsInGame() || pPlayer->IsFakeClient())
					continue;
				INetChannel *pChan = static_cast<INetChannel *>(g_pEngine->GetPlayerNetInfo(client));
				if (pChan)
					pChan->SendData(msg, false);
			}
		}
	}
}

static void BroadcastOpusFrame(const int16_t *pcm480)
{
	if (!g_pEngine)
		return;

	int maxClients = playerhelpers->GetMaxClients();
	if (maxClients >= MAX_VOICE_CLIENTS)
		maxClients = MAX_VOICE_CLIENTS - 1;
	uint32_t fromSlot = (g_iCustomSenderSlot >= 0 && g_iCustomSenderSlot < maxClients)
		? static_cast<uint32_t>(g_iCustomSenderSlot)
		: ((maxClients > 1) ? static_cast<uint32_t>(maxClients - 1) : 0u);

	uint8_t bucketMask = 0;
	for (int client = 1; client <= maxClients; client++)
	{
		if (g_bClientMuted[client])
			continue;
		IGamePlayer *pPlayer = playerhelpers->GetGamePlayer(client);
		if (!pPlayer || !pPlayer->IsInGame() || pPlayer->IsFakeClient())
			continue;

		INetChannel *pChan = static_cast<INetChannel *>(g_pEngine->GetPlayerNetInfo(client));
		if (!pChan)
			continue;

		// Only pause on genuine >0.60s client stall/Alt-Tab (never on normal ping jitter!),
		// and NEVER send mid-stream opusLen=0 reset packets which reset client sequence to 0 while server seq is >0!
		if (pChan->GetTimeSinceLastReceived() > 0.60f)
		{
			g_bClientStalled[client] = true;
			continue;
		}
		if (g_bClientStalled[client])
		{
			g_bClientStalled[client] = false;
		}

		int b = g_iClientVolBucket[client];
		if (b < 0 || b >= NUM_VOL_BUCKETS) b = NUM_VOL_BUCKETS - 1;
		bucketMask |= static_cast<uint8_t>(1u << b);
	}

	uint16_t seq = g_u16OpusSeq++;
	if (bucketMask == 0)
		return;

	// Offload Opus encoding to background vCore (0.00ms encoder CPU on the 15ms game tick!)
	OpusEncodeJob job;
	std::memcpy(job.pcm, pcm480, sizeof(job.pcm));
	job.bucketMask = bucketMask;
	job.globalGain = g_fGlobalGain;
	job.fromSlot = fromSlot;
	job.seq = seq;

	{
		std::lock_guard<std::mutex> lock(g_OpusInMutex);
		if (g_OpusInQueue.size() >= 4)
			g_OpusInQueue.pop_front();
		g_OpusInQueue.push_back(job);
	}
	g_OpusInCV.notify_one();
}

static void ResetAllOpusEncoders()
{
	g_bOpusResetPending.store(true, std::memory_order_release);
	{
		std::lock_guard<std::mutex> lock(g_OpusInMutex);
		g_OpusInQueue.clear();
	}
	{
		std::lock_guard<std::mutex> lock(g_OpusOutMutex);
		g_OpusOutQueue.clear();
	}
}

void VoiceDSP_OnLoad()
{
	InitCrc32Table();
	for (int i = 0; i < MAX_VOICE_CLIENTS; i++)
	{
		g_bClientMuted[i] = false;
		g_iClientVolBucket[i] = NUM_VOL_BUCKETS - 1; // 100% of global gain by default
		g_bClientStalled[i] = false;
	}

	for (int b = 0; b < NUM_VOL_BUCKETS; b++)
	{
		int err = 0;
		g_pOpusEnc[b] = opus_encoder_create(VOICE_SAMPLE_RATE, 1, OPUS_APPLICATION_AUDIO, &err);
		if (g_pOpusEnc[b] && err == OPUS_OK)
		{
			// 40 kbps CBR at 24kHz mono is transparent for music while keeping unreliable voice packets
			// compact (~100 bytes) so multi-player snapshots never drop or desync voice frames
			opus_encoder_ctl(g_pOpusEnc[b], OPUS_SET_BITRATE(40000));
			opus_encoder_ctl(g_pOpusEnc[b], OPUS_SET_VBR(0));
			opus_encoder_ctl(g_pOpusEnc[b], OPUS_SET_SIGNAL(OPUS_SIGNAL_MUSIC));
			opus_encoder_ctl(g_pOpusEnc[b], OPUS_SET_BANDWIDTH(OPUS_BANDWIDTH_FULLBAND));
			opus_encoder_ctl(g_pOpusEnc[b], OPUS_SET_INBAND_FEC(0));
			opus_encoder_ctl(g_pOpusEnc[b], OPUS_SET_PACKET_LOSS_PERC(0));
			opus_encoder_ctl(g_pOpusEnc[b], OPUS_SET_COMPLEXITY(5));
		}
		else
		{
			g_pOpusEnc[b] = nullptr;
		}
	}

	g_LastFrameTime = std::chrono::steady_clock::now();
	g_dAccumMs = 0.0;

	if (!g_bOpusWorkerRunning.load())
	{
		g_bOpusWorkerRunning.store(true);
		g_OpusThread = std::thread(OpusWorkerLoop);
	}
}

static void CloseStreamFile()
{
	if (g_pStreamFp)
	{
		std::fclose(g_pStreamFp);
		g_pStreamFp = nullptr;
	}
	g_bStreamPlaying = false;
	g_iStreamEofTicks = 0;
}

void VoiceDSP_OnUnload()
{
	g_bOpusWorkerRunning.store(false);
	g_OpusInCV.notify_all();
	if (g_OpusThread.joinable())
		g_OpusThread.join();

	{
		std::lock_guard<std::mutex> lock(g_OpusInMutex);
		g_OpusInQueue.clear();
	}
	{
		std::lock_guard<std::mutex> lock(g_OpusOutMutex);
		g_OpusOutQueue.clear();
	}

	g_bFilePlaying = false;
	g_FilePCM.clear();
	CloseStreamFile();
	CloseUdpSocket();
	for (int b = 0; b < NUM_VOL_BUCKETS; b++)
	{
		if (g_pOpusEnc[b])
		{
			opus_encoder_destroy(g_pOpusEnc[b]);
			g_pOpusEnc[b] = nullptr;
		}
	}
}

void VoiceDSP_OnGameFrame(bool simulating)
{
	if (!g_pOpusEnc[0])
		return;

	FlushEncodedVoiceBatches();

	if (g_bUdpActive)
		PollUdpSocket();

	bool hasAudio = g_bStreamPlaying || g_bFilePlaying || (g_bUdpActive && g_UdpPCM.size() >= VOICE_FRAME_SAMPLES);
	auto now = std::chrono::steady_clock::now();
	double elapsedMs = std::chrono::duration<double, std::milli>(now - g_LastFrameTime).count();
	g_LastFrameTime = now;

	if (!hasAudio)
	{
		g_dAccumMs = 0.0;
		return;
	}

	if (elapsedMs > 40.0)
		elapsedMs = 40.0;
	g_dAccumMs += elapsedMs;
	if (g_dAccumMs > 40.0)
		g_dAccumMs = 40.0;

	// Never burst multiple 20ms Opus frames in a single 15ms server tick (prevents CVoiceChannel ring-buffer overflow
	// during VScript/physics hitches on BigCity air ducts or client Alt-Tab frame clumps!)
	int sent = 0;
	while (g_dAccumMs >= 20.0 && sent < 1)
	{
		int16_t frame[VOICE_FRAME_SAMPLES];
		bool gotFrame = false;

		if (g_bUdpActive && g_UdpPCM.size() >= VOICE_FRAME_SAMPLES)
		{
			for (int i = 0; i < VOICE_FRAME_SAMPLES; i++)
			{
				frame[i] = g_UdpPCM.front();
				g_UdpPCM.pop_front();
			}
			gotFrame = true;
		}
		else if (g_bStreamPlaying && g_pStreamFp)
		{
			size_t nRead = std::fread(frame, sizeof(int16_t), VOICE_FRAME_SAMPLES, g_pStreamFp);
			if (nRead == VOICE_FRAME_SAMPLES)
			{
				g_iStreamEofTicks = 0;
				gotFrame = true;
			}
			else
			{
				// Seek back partial read if ffmpeg is still writing, wait up to 4s before ending
				if (nRead > 0)
					std::fseek(g_pStreamFp, -static_cast<long>(nRead * sizeof(int16_t)), SEEK_CUR);
				std::clearerr(g_pStreamFp);
				g_iStreamEofTicks++;
				if (g_iStreamEofTicks >= 200)
				{
					CloseStreamFile();
				}
				g_dAccumMs -= 20.0;
				break;
			}
		}
		else if (g_bFilePlaying && !g_FilePCM.empty())
		{
			for (int i = 0; i < VOICE_FRAME_SAMPLES; i++)
			{
				if (g_nFileCursor < g_FilePCM.size())
				{
					frame[i] = g_FilePCM[g_nFileCursor++];
				}
				else if (g_bFileLoop)
				{
					g_nFileCursor = 0;
					frame[i] = g_FilePCM[g_nFileCursor++];
				}
				else
				{
					frame[i] = 0;
				}
			}
			gotFrame = true;
			if (!g_bFileLoop && g_nFileCursor >= g_FilePCM.size())
			{
				g_bFilePlaying = false;
				g_FilePCM.clear();
				g_nFileCursor = 0;
			}
		}

		if (!gotFrame)
			break;

		BroadcastOpusFrame(frame);
		g_dAccumMs -= 20.0;
		sent++;
	}
}

// =========================================================================
// SourcePawn Natives
// =========================================================================

static cell_t Native_VoicePlayFile(IPluginContext *pContext, const cell_t *params)
{
	char *relPath = nullptr;
	pContext->LocalToString(params[1], &relPath);
	bool loop = (params[2] != 0);
	if (!relPath || relPath[0] == '\0')
		return 0;

	char fullPath[PLATFORM_MAX_PATH];
	smutils->BuildPath(Path_SM, fullPath, sizeof(fullPath), "data/forge_audio/%s", relPath);

	g_bFilePlaying = false;
	g_FilePCM.clear();
	g_nFileCursor = 0;
	CloseStreamFile();

	// Progressive streaming for raw 24kHz mono .pcm files (supports 50+ min mixes & live streams with 0 MB RAM!)
	size_t pathLen = std::strlen(relPath);
	if (!loop && pathLen >= 4 && strcasecmp(relPath + pathLen - 4, ".pcm") == 0)
	{
		FILE *fp = std::fopen(fullPath, "rb");
		if (!fp)
			return 0;
		g_pStreamFp = fp;
		g_bStreamPlaying = true;
		g_iStreamEofTicks = 0;
		g_dAccumMs = 0.0;
		g_u16OpusSeq = 0;
		ResetAllOpusEncoders();
		return 1;
	}

	std::vector<int16_t> pcm;
	if (!LoadAudioTo24kMono(fullPath, pcm))
		return 0;

	g_FilePCM.swap(pcm);
	g_nFileCursor = 0;
	g_bFileLoop = loop;
	g_bFilePlaying = true;
	g_dAccumMs = 0.0;
	g_u16OpusSeq = 0;
	ResetAllOpusEncoders();
	return 1;
}

static cell_t Native_VoiceStop(IPluginContext *pContext, const cell_t *params)
{
	g_bFilePlaying = false;
	g_FilePCM.clear();
	g_nFileCursor = 0;
	CloseStreamFile();
	CloseUdpSocket();
	return 1;
}

static cell_t Native_VoiceStartUDP(IPluginContext *pContext, const cell_t *params)
{
	int port = params[1];
	if (port < 1024 || port > 65535)
		port = 27099;

	CloseUdpSocket();

	int sock = ::socket(AF_INET, SOCK_DGRAM, 0);
	if (sock < 0)
		return 0;

	int reuse = 1;
	::setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));

	int flags = ::fcntl(sock, F_GETFL, 0);
	::fcntl(sock, F_SETFL, flags | O_NONBLOCK);

	sockaddr_in addr;
	std::memset(&addr, 0, sizeof(addr));
	addr.sin_family = AF_INET;
	addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	addr.sin_port = htons(static_cast<uint16_t>(port));

	if (::bind(sock, reinterpret_cast<sockaddr *>(&addr), sizeof(addr)) < 0)
	{
		::close(sock);
		return 0;
	}

	g_iUdpSocket = sock;
	g_bUdpActive = true;
	g_dAccumMs = 0.0;
	return 1;
}

static cell_t Native_VoiceSetClientMute(IPluginContext *pContext, const cell_t *params)
{
	int client = params[1];
	bool muted = (params[2] != 0);
	if (client <= 0 || client >= MAX_VOICE_CLIENTS)
		return 0;
	g_bClientMuted[client] = muted;
	return 1;
}

static cell_t Native_VoiceSetGain(IPluginContext *pContext, const cell_t *params)
{
	float gain = sp_ctof(params[1]);
	if (gain < 0.0f) gain = 0.0f;
	if (gain > 2.0f) gain = 2.0f;
	g_fGlobalGain = gain;
	return 1;
}

static cell_t Native_VoiceIsPlaying(IPluginContext *pContext, const cell_t *params)
{
	return (g_bStreamPlaying || g_bFilePlaying || (g_bUdpActive && !g_UdpPCM.empty())) ? 1 : 0;
}

static cell_t Native_VoiceSetSenderSlot(IPluginContext *pContext, const cell_t *params)
{
	int client = params[1];
	if (client <= 0 || client >= MAX_VOICE_CLIENTS)
	{
		g_iCustomSenderSlot = -1;
		return 1;
	}
	g_iCustomSenderSlot = client - 1; // SVC_VoiceData m_nFromClient is 0-indexed
	return 1;
}

static cell_t Native_VoiceSetClientVol(IPluginContext *pContext, const cell_t *params)
{
	int client = params[1];
	int pct = params[2];
	if (client <= 0 || client >= MAX_VOICE_CLIENTS)
		return 0;

	if (pct <= 0)
	{
		g_bClientMuted[client] = true;
		return 1;
	}
	g_bClientMuted[client] = false;
	if (pct <= 35)      g_iClientVolBucket[client] = 0; // 25%
	else if (pct <= 62) g_iClientVolBucket[client] = 1; // 50%
	else if (pct <= 87) g_iClientVolBucket[client] = 2; // 75%
	else                g_iClientVolBucket[client] = 3; // 100%
	return 1;
}

const sp_nativeinfo_t g_VoiceDSPNatives[] =
{
	{ "ForgeVoice_PlayFile",      Native_VoicePlayFile },
	{ "ForgeVoice_Stop",          Native_VoiceStop },
	{ "ForgeVoice_StartUDP",      Native_VoiceStartUDP },
	{ "ForgeVoice_SetClientMute", Native_VoiceSetClientMute },
	{ "ForgeVoice_SetGain",       Native_VoiceSetGain },
	{ "ForgeVoice_IsPlaying",     Native_VoiceIsPlaying },
	{ "ForgeVoice_SetSenderSlot", Native_VoiceSetSenderSlot },
	{ "ForgeVoice_SetClientVol",  Native_VoiceSetClientVol },
	{ nullptr, nullptr }
};
