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

-- Names the suite reads but must never assign: Control4's runtime functions and
-- what the vendored libraries and src/lib define.
read_globals = {
  "AES_DEC_DEFAULTS", "AES_ENC_DEFAULTS", "APIBase", "AddVariable", "AsciiCharsByTag", "Bind",
  "BuildRoomHierarchy", "C2F", "C4", "C4SystemEvents", "COMMON_HANDLERS_VER", "COMMON_LIB_VER",
  "COMMON_TIMER_VER", "COMMON_URL_VER", "COMMON_WEBSOCKET_VER", "CONTEXT", "CancelTimer",
  "CelsiusFromParams", "ChangeTimer", "CheckMinimumVersion", "ConcatLists", "ConstructJWT",
  "ConvertTime", "CopyTable", "CreateXML", "DATA", "DC_OnDriverStatus", "DC_PID", "DC_X",
  "DEBUGPRINT", "DEBUG_TIMER", "DEBUG_URL", "DEFAULT_URL_ARGS", "DIGITAL_AUDIO_VARS",
  "Deserialize", "DeserializeSafe", "DeviceUpdated", "ETag", "EscapeForLuaPattern", "ExpireTimer",
  "F2C", "FileRead", "FileWrite", "GenerateTagChars", "GetAgentId", "GetCommandParamList",
  "GetConditionals", "GetConnections", "GetDevice", "GetDeviceBindings", "GetDeviceData",
  "GetDeviceDisplayNameOrId", "GetDeviceProperties", "GetDriverVersion", "GetFileName",
  "GetLocationInfo", "GetNextSchedulerOccurrence", "GetPathToDevice", "GetProject",
  "GetPropertyResetValues", "GetRandomString", "GetTableSize", "GetTimeNumber", "GetTimeString",
  "GetTruthy", "GlobalTicketHandlers", "HandlerDebug", "HideCurrentPopupEverywhere",
  "HideProxyInAllRooms", "InRange", "InstallDrivers", "IsDayTime", "IsEmpty",
  "IsFirstInstanceOfDriver", "IsList", "JSON", "KillAllTimers",
  "LOCALE_USES_COMMA_DECIMAL_SEPARATORS", "MAX_CACHE", "MakeAscii", "MakeTagged", "MakeURL",
  "MinifyXml", "NearestValue", "ODE", "ONE_DAY", "ONE_HOUR", "ONE_MINUTE", "ONE_SECOND",
  "ON_HANDLER_ERROR", "ON_TIMER_ERROR", "ON_UNHANDLED_REJECTION", "OVC", "PROJECT_ITEM_TYPES",
  "PROJECT_VARS", "ParseDeviceIdList", "ParseDeviceIdPropertyList", "ParseXml",
  "PersistDeleteValue", "PersistGetValue", "PersistSetValue", "Print", "PrintCookies",
  "ProcessResponse", "ProjectLayout", "Properties", "PropertyConfig", "PropertyLists",
  "PropertyVisibility", "ROOM_VARS", "RefreshNavs", "RegexEscape", "RegisterDeviceEvent",
  "RegisterVariableListener", "RelativeTime", "RenameDevice",
  "SHA_ENC_DEFAULTS", "SSDP", "SaltedDecrypt", "SaltedEncrypt", "Select", "SendSecretToDevice",
  "SendSecretToProxy", "SendToDevice", "SendToNetwork", "SendToProxy", "SendUIRequest",
  "SensorValueParams", "Serialize", "SerializeSafe", "SetDeviceProperties", "SetPropertyVisible",
  "SetTimer", "SetVariable", "KeepOnlyInThisRoom", "ShowInRoom", "ShowPopupEverywhere", "SortList", "TC", "TableDeepCopy",
  "TableKeys", "TableLength", "TableMap", "TableMerge", "TableReverse", "TableValues", "TagCharsByAscii",
  "TemperatureScaleLetter", "Timer", "TimerFunctions", "ToCelsius", "URLDecode", "URLEncode",
  "USER_AGENT", "USE_NEW_URL", "UniqueList", "UnlockC4ZRoot", "UnregisterDeviceEvent",
  "UnregisterVariableListener", "UpdateProperty", "UpdatePropertyList", "ValidVarTypes",
  "Variables", "VersionCheck", "WebSocket", "XMLCapture", "XMLDecode", "XMLEncode", "XMLTag",
  "XMLgCapture", "_", "assertInt", "bininsert", "c2f", "dbg", "dbgdump", "delay", "f2c", "gettext",
  "getvartext", "reject", "resolve", "round", "roundNearestHalf", "to_hex", "toboolean",
  "tofinite", "tointeger", "tonumber_expect_comma", "tonumber_expect_period", "tonumber_locale",
  "tonumber_native", "toport", "tostring_native", "tostring_return_comma",
  "tostring_return_period", "uint16To2Bytes", "uint32To4Bytes", "urlCustom", "urlDelete", "urlDo",
  "urlGet", "urlPost", "urlPut",
}

-- Names the suite assigns by design: Director's callbacks, the handler tables
-- drivers fill (EC, OPC, RFP and the like), persisted data and debug switches,
-- and the template updater's DRIVER_GITHUB_REPO and UpdateDrivers.
globals = {
  "BrowseHALightDevices", "DEBUG_RFN", "DEBUG_WEBSOCKET", "DRIVER_GITHUB_REPO", "EC", "ExecuteCommand", "GCPL", "OBC",
  "OCS", "OPC", "OSE", "OWVC", "OnBindingChanged", "OnConnectionStatusChanged", "OnDeviceEvent",
  "OnDriverDestroyed", "OnDriverInit", "OnDriverLateInit", "OnPropertyChanged", "OnSystemEvent",
  "OnVariableChanged", "OnWatchedVariableChanged", "PersistData", "RFN", "RFP", "ReceivedAsync",
  "ReceivedFromNetwork", "ReceivedFromProxy", "TestCondition", "UIR", "UIRequest", "UpdateDrivers",
}

-- Extend template files, delivered by Copier. A build leaves out one of foundation's two
-- assignments, and it sets the flag src/lib reads.
files["src/extend/foundation.lua"] = { globals = { "gInitialized" }, ignore = { "311" } }
files["src/extend/batch.lua"] = { ignore = { "311" } }
