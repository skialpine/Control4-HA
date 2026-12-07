-- luacheck configuration (make check-luacheck; CI runs it with make check).
--
-- Director runs drivers on LuaJIT. These names are globals by design: Control4's
-- runtime provides some (C4, Properties, Variables, the RFP/EC/OPC handler tables),
-- the vendored drivers-common-public library and src/lib define the rest, and the
-- drivers set Director's callbacks (OnDriverInit and the like). Any other global a
-- file reads or sets is reported. Vendored code and the files copied from the
-- driver template (src/lib and src/constants.lua, recorded by hash in
-- provenance/sources.json) are not ours to lint: a fix to them goes upstream.
std = "luajit"
exclude_files = {
  "vendor/**",
  "src/lib/**",
  "src/constants.lua",
  "build/**",
  "dist/**",
  ".cache/**",
  "node_modules/**",
}

-- Callbacks keep the parameters Director passes, used or not.
unused_args = false

-- StyLua sets the line length (make fmt-lua).
max_line_length = false

-- An empty branch carries a comment saying why nothing happens there.
ignore = { "542" }

-- Control4's runtime.
read_globals = {
  "C4SystemEvents",
}

globals = {
  "AES_DEC_DEFAULTS", "AES_ENC_DEFAULTS", "APIBase", "AddVariable", "AsciiCharsByTag", "Bind",
  "BrowseHALightDevices", "BuildRoomHierarchy", "C2F", "C4", "COMMON_HANDLERS_VER",
  "COMMON_LIB_VER", "COMMON_TIMER_VER", "COMMON_URL_VER", "COMMON_WEBSOCKET_VER", "CONTEXT",
  "CancelTimer", "CelsiusFromParams", "ChangeTimer", "CheckMinimumVersion", "ConcatLists",
  "ConstructJWT", "ConvertTime", "CopyTable", "CreateXML", "DATA", "DC_OnDriverStatus", "DC_PID",
  "DC_X", "DEBUGPRINT", "DEBUG_RFN", "DEBUG_TIMER", "DEBUG_URL", "DEBUG_WEBSOCKET",
  "DEFAULT_URL_ARGS", "DIGITAL_AUDIO_VARS", "Deserialize", "DeserializeSafe", "DeviceUpdated",
  "EC", "ETag", "EscapeForLuaPattern", "ExecuteCommand", "ExpireTimer", "F2C", "FileRead",
  "FileWrite", "GCPL", "GenerateTagChars", "GetAgentId", "GetCommandParamList", "GetConditionals",
  "GetConnections", "GetDevice", "GetDeviceBindings", "GetDeviceData", "GetDeviceDisplayNameOrId",
  "GetDeviceProperties", "GetDriverVersion", "GetFileName", "GetLocationInfo",
  "GetNextSchedulerOccurrence", "GetPathToDevice", "GetProject", "GetPropertyResetValues",
  "GetRandomString", "GetTableSize", "GetTimeNumber", "GetTimeString", "GetTruthy",
  "GlobalTicketHandlers", "HandlerDebug", "HideCurrentPopupEverywhere", "HideProxyInAllRooms",
  "InRange", "InstallDrivers", "IsDayTime", "IsEmpty", "IsFirstInstanceOfDriver", "IsList", "JSON",
  "KillAllTimers", "LOCALE_USES_COMMA_DECIMAL_SEPARATORS", "MAX_CACHE", "MakeAscii", "MakeTagged",
  "MakeURL", "MinifyXml", "NearestValue", "OBC", "OCS", "ODE", "ONE_DAY", "ONE_HOUR", "ONE_MINUTE",
  "ONE_SECOND", "ON_HANDLER_ERROR", "ON_TIMER_ERROR", "ON_UNHANDLED_REJECTION", "OPC", "OSE",
  "OVC", "OWVC", "OnBindingChanged", "OnConnectionStatusChanged", "OnDeviceEvent",
  "OnDriverDestroyed", "OnDriverInit", "OnDriverLateInit", "OnPropertyChanged", "OnSystemEvent",
  "OnVariableChanged", "OnWatchedVariableChanged", "PROJECT_ITEM_TYPES", "PROJECT_VARS",
  "ParseDeviceIdList", "ParseDeviceIdPropertyList", "ParseXml", "PersistData",
  "PersistDeleteValue", "PersistGetValue", "PersistSetValue", "Print", "PrintCookies",
  "ProcessResponse", "ProjectLayout", "Properties", "PropertyConfig", "PropertyLists",
  "PropertyVisibility", "RFN", "RFP", "ROOM_VARS", "ReceivedAsync", "ReceivedFromNetwork",
  "ReceivedFromProxy", "RefreshNavs", "RegexEscape", "RegisterDeviceEvent",
  "RegisterVariableListener", "RelativeTime", "ReloadDriverArchive", "RenameDevice",
  "SHA_ENC_DEFAULTS", "SSDP", "SaltedDecrypt", "SaltedEncrypt", "Select", "SendSecretToDevice",
  "SendSecretToProxy", "SendToDevice", "SendToNetwork", "SendToProxy", "SendUIRequest",
  "SensorValueParams", "Serialize", "SerializeSafe", "SetDeviceProperties", "SetPropertyVisible",
  "SetTimer", "SetVariable", "ShowPopupEverywhere", "SortList", "TC", "TableDeepCopy", "TableKeys",
  "TableLength", "TableMap", "TableReverse", "TableValues", "TagCharsByAscii",
  "TemperatureScaleLetter", "TestCondition", "Timer", "TimerFunctions", "ToCelsius", "UIR",
  "UIRequest", "URLDecode", "URLEncode", "USER_AGENT", "USE_NEW_URL", "UniqueList",
  "UnlockC4ZRoot", "UnregisterDeviceEvent", "UnregisterVariableListener", "UpdateProperty",
  "UpdatePropertyList", "ValidVarTypes", "Variables", "VersionCheck", "WebSocket", "XMLCapture",
  "XMLDecode", "XMLEncode", "XMLTag", "XMLgCapture", "_", "assertInt", "bininsert", "c2f", "dbg",
  "dbgdump", "delay", "f2c", "gettext", "getvartext", "reject", "resolve", "round",
  "roundNearestHalf", "to_hex", "toboolean", "tofinite", "tointeger", "tonumber_expect_comma",
  "tonumber_expect_period", "tonumber_locale", "tonumber_native", "toport", "tostring_native",
  "tostring_return_comma", "tostring_return_period", "uint16To2Bytes", "uint32To4Bytes",
  "urlCustom", "urlDelete", "urlDo", "urlGet", "urlPost", "urlPut",
}
