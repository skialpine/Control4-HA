-- Independently authored suite entry point; AGPL-3.0.
require("ha.device-driver").install("humidifier", require("ha.humidifier-adapter").new)
