-- Independently authored suite entry point; AGPL-3.0.
require("ha.device-driver").install("relay", require("ha.switch-adapter").relay)
