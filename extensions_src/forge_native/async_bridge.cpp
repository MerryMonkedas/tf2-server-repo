#include "extension.h"
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <deque>
#include <mutex>
#include <string>
#include <thread>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <unistd.h>

struct AsyncFileJob
{
	std::string fullPath;
	std::string content;
};

struct IpcMessage
{
	std::string topic;
	std::string payload;
};

static std::thread g_WorkerThread;
static std::atomic<bool> g_bWorkerRunning(false);
static std::mutex g_JobMutex;
static std::condition_variable g_JobCV;

static std::deque<AsyncFileJob> g_FileQueue;
static std::deque<IpcMessage> g_IpcOutQueue;

static std::mutex g_IpcInMutex;
static std::deque<IpcMessage> g_IpcInQueue;

static int g_iIpcSock = -1;
static int g_iIpcDaemonPort = 8767;

static std::atomic<uint32_t> g_u32FilesWritten(0);
static std::atomic<uint32_t> g_u32IpcInCount(0);
static std::atomic<uint32_t> g_u32IpcOutCount(0);

static constexpr size_t MAX_FILE_QUEUE = 64;
static constexpr size_t MAX_IPC_QUEUE = 128;

static void CloseIpcSocket()
{
	if (g_iIpcSock >= 0)
	{
		::close(g_iIpcSock);
		g_iIpcSock = -1;
	}
}

static void WorkerLoop()
{
	while (g_bWorkerRunning.load(std::memory_order_relaxed))
	{
		AsyncFileJob fileJob;
		bool hasFile = false;
		IpcMessage outMsg;
		bool hasOut = false;

		{
			std::unique_lock<std::mutex> lock(g_JobMutex);
			if (g_FileQueue.empty() && g_IpcOutQueue.empty())
			{
				g_JobCV.wait_for(lock, std::chrono::milliseconds(15));
			}

			if (!g_FileQueue.empty())
			{
				fileJob = std::move(g_FileQueue.front());
				g_FileQueue.pop_front();
				hasFile = true;
			}
			else if (!g_IpcOutQueue.empty())
			{
				outMsg = std::move(g_IpcOutQueue.front());
				g_IpcOutQueue.pop_front();
				hasOut = true;
			}
		}

		// 1. Atomic write: write to <path>.tmp then rename() so readers never see truncated JSON
		if (hasFile)
		{
			std::string tmpPath = fileJob.fullPath + ".tmp";
			FILE *fp = std::fopen(tmpPath.c_str(), "wb");
			if (fp)
			{
				if (!fileJob.content.empty())
					std::fwrite(fileJob.content.data(), 1, fileJob.content.size(), fp);
				std::fflush(fp);
				std::fclose(fp);
				if (std::rename(tmpPath.c_str(), fileJob.fullPath.c_str()) == 0)
					g_u32FilesWritten.fetch_add(1, std::memory_order_relaxed);
				else
					std::remove(tmpPath.c_str());
			}
		}

		// 2. Outgoing loopback UDP IPC datagram to companion VPS daemon
		if (hasOut && g_iIpcSock >= 0)
		{
			std::string packet = outMsg.topic + "|" + outMsg.payload;
			if (packet.size() > 1400)
				packet.resize(1400);

			struct sockaddr_in dst;
			std::memset(&dst, 0, sizeof(dst));
			dst.sin_family = AF_INET;
			dst.sin_port = htons(static_cast<uint16_t>(g_iIpcDaemonPort));
			dst.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

			ssize_t sent = ::sendto(g_iIpcSock, packet.data(), packet.size(), 0,
				reinterpret_cast<struct sockaddr *>(&dst), sizeof(dst));
			if (sent > 0)
				g_u32IpcOutCount.fetch_add(1, std::memory_order_relaxed);
		}

		// 3. Drain non-blocking incoming loopback UDP IPC datagrams
		if (g_iIpcSock >= 0)
		{
			char rxBuf[1500];
			struct sockaddr_in src;
			socklen_t srcLen = sizeof(src);

			for (int iter = 0; iter < 16; iter++)
			{
				ssize_t n = ::recvfrom(g_iIpcSock, rxBuf, sizeof(rxBuf) - 1, 0,
					reinterpret_cast<struct sockaddr *>(&src), &srcLen);
				if (n <= 0)
					break;
				// Strictly accept loopback packets only
				if (src.sin_addr.s_addr != htonl(INADDR_LOOPBACK))
					continue;

				rxBuf[n] = '\0';
				const char *sep = std::strchr(rxBuf, '|');
				IpcMessage msg;
				if (sep)
				{
					msg.topic.assign(rxBuf, static_cast<size_t>(sep - rxBuf));
					msg.payload.assign(sep + 1);
				}
				else
				{
					msg.topic = "raw";
					msg.payload.assign(rxBuf);
				}

				{
					std::lock_guard<std::mutex> inLock(g_IpcInMutex);
					if (g_IpcInQueue.size() >= MAX_IPC_QUEUE)
						g_IpcInQueue.pop_front();
					g_IpcInQueue.push_back(std::move(msg));
				}
				g_u32IpcInCount.fetch_add(1, std::memory_order_relaxed);
			}
		}
	}
}

void AsyncBridge_OnLoad()
{
	if (g_bWorkerRunning.load())
		return;

	g_bWorkerRunning.store(true);
	g_WorkerThread = std::thread(WorkerLoop);
}

void AsyncBridge_OnUnload()
{
	g_bWorkerRunning.store(false);
	g_JobCV.notify_all();

	if (g_WorkerThread.joinable())
		g_WorkerThread.join();

	CloseIpcSocket();

	{
		std::lock_guard<std::mutex> lock(g_JobMutex);
		g_FileQueue.clear();
		g_IpcOutQueue.clear();
	}
	{
		std::lock_guard<std::mutex> lock(g_IpcInMutex);
		g_IpcInQueue.clear();
	}
}

// native bool ForgeAsync_WriteFile(const char[] relPath, const char[] content);
static cell_t Native_AsyncWriteFile(IPluginContext *pContext, const cell_t *params)
{
	char *relPath = nullptr;
	char *content = nullptr;
	pContext->LocalToString(params[1], &relPath);
	pContext->LocalToString(params[2], &content);
	if (!relPath || relPath[0] == '\0' || !content)
		return 0;

	// Reject directory traversal
	if (std::strstr(relPath, "..") != nullptr || relPath[0] == '/' || relPath[0] == '\\')
		return 0;

	char fullPath[PLATFORM_MAX_PATH];
	smutils->BuildPath(Path_SM, fullPath, sizeof(fullPath), "%s", relPath);

	{
		std::lock_guard<std::mutex> lock(g_JobMutex);
		// Coalesce pending write to same file so rapid status updates never pile up
		for (auto &existing : g_FileQueue)
		{
			if (existing.fullPath == fullPath)
			{
				existing.content = content;
				g_JobCV.notify_one();
				return 1;
			}
		}
		if (g_FileQueue.size() >= MAX_FILE_QUEUE)
			return 0;

		AsyncFileJob job;
		job.fullPath = fullPath;
		job.content = content;
		g_FileQueue.push_back(std::move(job));
	}

	g_JobCV.notify_one();
	return 1;
}

// native bool ForgeAsync_StartIPC(int listenPort = 8766, int daemonPort = 8767);
static cell_t Native_AsyncStartIPC(IPluginContext *pContext, const cell_t *params)
{
	int listenPort = params[1];
	int daemonPort = params[2];
	if (listenPort < 1024 || listenPort > 65535) listenPort = 8766;
	if (daemonPort < 1024 || daemonPort > 65535) daemonPort = 8767;

	g_iIpcDaemonPort = daemonPort;

	if (g_iIpcSock >= 0)
		return 1;

	int sock = ::socket(AF_INET, SOCK_DGRAM, 0);
	if (sock < 0)
		return 0;

	int reuse = 1;
	::setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));

	int flags = ::fcntl(sock, F_GETFL, 0);
	if (flags >= 0)
		::fcntl(sock, F_SETFL, flags | O_NONBLOCK);

	struct sockaddr_in addr;
	std::memset(&addr, 0, sizeof(addr));
	addr.sin_family = AF_INET;
	addr.sin_port = htons(static_cast<uint16_t>(listenPort));
	addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

	if (::bind(sock, reinterpret_cast<struct sockaddr *>(&addr), sizeof(addr)) < 0)
	{
		::close(sock);
		return 0;
	}

	g_iIpcSock = sock;
	return 1;
}

// native bool ForgeAsync_SendIPC(const char[] topic, const char[] payload);
static cell_t Native_AsyncSendIPC(IPluginContext *pContext, const cell_t *params)
{
	if (g_iIpcSock < 0)
		return 0;

	char *topic = nullptr;
	char *payload = nullptr;
	pContext->LocalToString(params[1], &topic);
	pContext->LocalToString(params[2], &payload);
	if (!topic || !payload)
		return 0;

	{
		std::lock_guard<std::mutex> lock(g_JobMutex);
		if (g_IpcOutQueue.size() >= MAX_IPC_QUEUE)
			g_IpcOutQueue.pop_front();
		IpcMessage msg;
		msg.topic = topic;
		msg.payload = payload;
		g_IpcOutQueue.push_back(std::move(msg));
	}
	g_JobCV.notify_one();
	return 1;
}

// native bool ForgeAsync_PopIPC(char[] outTopic, int maxTopic, char[] outPayload, int maxPayload);
static cell_t Native_AsyncPopIPC(IPluginContext *pContext, const cell_t *params)
{
	IpcMessage msg;
	{
		std::lock_guard<std::mutex> lock(g_IpcInMutex);
		if (g_IpcInQueue.empty())
			return 0;
		msg = std::move(g_IpcInQueue.front());
		g_IpcInQueue.pop_front();
	}

	pContext->StringToLocal(params[1], params[2], msg.topic.c_str());
	pContext->StringToLocal(params[3], params[4], msg.payload.c_str());
	return 1;
}

// native bool ForgeAsync_GetStats(int &filesWritten, int &ipcIn, int &ipcOut, int &queueDepth);
static cell_t Native_AsyncGetStats(IPluginContext *pContext, const cell_t *params)
{
	cell_t *pFiles = nullptr, *pIn = nullptr, *pOut = nullptr, *pDepth = nullptr;
	pContext->LocalToPhysAddr(params[1], &pFiles);
	pContext->LocalToPhysAddr(params[2], &pIn);
	pContext->LocalToPhysAddr(params[3], &pOut);
	pContext->LocalToPhysAddr(params[4], &pDepth);

	int depth = 0;
	{
		std::lock_guard<std::mutex> lock(g_JobMutex);
		depth = static_cast<int>(g_FileQueue.size() + g_IpcOutQueue.size());
	}

	if (pFiles) *pFiles = static_cast<cell_t>(g_u32FilesWritten.load(std::memory_order_relaxed));
	if (pIn)    *pIn    = static_cast<cell_t>(g_u32IpcInCount.load(std::memory_order_relaxed));
	if (pOut)   *pOut   = static_cast<cell_t>(g_u32IpcOutCount.load(std::memory_order_relaxed));
	if (pDepth) *pDepth = depth;
	return 1;
}

const sp_nativeinfo_t g_AsyncBridgeNatives[] =
{
	{ "ForgeAsync_WriteFile", Native_AsyncWriteFile },
	{ "ForgeAsync_StartIPC",  Native_AsyncStartIPC },
	{ "ForgeAsync_SendIPC",   Native_AsyncSendIPC },
	{ "ForgeAsync_PopIPC",    Native_AsyncPopIPC },
	{ "ForgeAsync_GetStats",  Native_AsyncGetStats },
	{ nullptr, nullptr }
};
