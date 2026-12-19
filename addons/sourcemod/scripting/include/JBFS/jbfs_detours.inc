public MRESReturn Detour_OnInitPickedUpWeapon_Post(int pThis, DHookParam hParams)
{
    OnTakeWeapon( DHookGetParam(hParams,1),DHookGetParam(hParams,2))
    return MRES_Ignored;
}