return require("extend.credentials")({
  ca = { key = "HA.TrustedCertificate", file = "ha-trusted-ca.pem" },
  cert = { key = "HA.ClientCertificate", file = "ha-client-cert.pem" },
  key = { key = "HA.ClientPrivateKey", file = "ha-client-key.pem", private = true },
})
