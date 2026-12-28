# Required plain Nomad vars:
#
#   matrix_server_name
#     Matrix homeserver identity. This becomes the MXID domain in user IDs like
#     @alice:example.com. This is often the apex domain, not the service host.
#     Example: example.com
#
#   matrix_client_hostname
#     Public hostname for Matrix client-server API traffic. HAProxy routes this
#     host to Tuwunel's HTTP listener.
#     Example: matrix.example.com
#
#   matrix_client_base_url
#     Full external client API base URL published in /.well-known/matrix/client
#     and used by SSO callbacks.
#     Example: https://matrix.example.com
#
#   matrix_element_hostname
#     Public hostname for the Element Web Matrix client.
#     Example: element.example.com
#
#   matrix_well_known_hostname
#     Hostname where /.well-known/matrix/* is served. HAProxy uses
#     smartstack:proxypath to forward only that path to the Matrix service.
#     Example: example.com
#
#   matrix_federation_hostname
#     Public hostname for Matrix federation traffic on the load balancer.
#     This can be the same host as matrix_client_hostname.
#     Example: matrix.example.com
#
#   matrix_federation_server
#     Value published in /.well-known/matrix/server for remote homeservers.
#     Include the external federation port when using a non-default endpoint.
#     Example: matrix.example.com:8448
#
#   matrix_rtc_hostname
#     Public hostname for MatrixRTC / LiveKit traffic (websockets and the
#     LiveKit API). Tuwunel itself issues the LiveKit tokens.
#     Example: matrix-rtc.example.com
#
#   issuer_url
#     OpenID Connect issuer URL. For Authserver this is the /o2 endpoint.
#     Example: https://auth.example.com/o2
#

variable "matrix_server_name" {
    type        = string
    description = "Matrix homeserver identity, e.g. example.com"
}

variable "matrix_client_hostname" {
    type        = string
    description = "Public hostname for Matrix client-server API traffic, e.g. matrix.example.com"
}

variable "matrix_client_baseurl" {
    type        = string
    description = "Full external client API base URL published in /.well-known/matrix/client, e.g. https://matrix.example.com"
}

variable "matrix_element_hostname" {
    type        = string
    description = "Public hostname for the Element Web Matrix client, e.g. element.example.com"
}

variable "matrix_well_known_hostname" {
    type        = string
    description = "Hostname where /.well-known/matrix/* is served, e.g. example.com"
}

variable "matrix_federation_hostname" {
    type        = string
    description = "Public hostname for Matrix federation traffic, e.g. matrix.example.com"
}

variable "matrix_federation_server" {
    type        = string
    description = "Value published in /.well-known/matrix/server for remote homeservers, e.g. matrix.example.com:8448"
}

variable "matrix_rtc_hostname" {
    type        = string
    description = "Public hostname for MatrixRTC / LiveKit traffic, e.g. matrix-rtc.example.com"
}

variable "issuer_url" {
    type        = string
    description = "OpenID Connect issuer URL for Authserver, e.g. https://auth.example.com/o2"
}

variable "livekit_external_ipv4" {
    type        = string
    description = "External IPv4 address to advertise to LiveKit clients. If empty, Livekit will use Google's STUN servers to find it. Mostly useful for testing setups."
}

variable "livekit_external_ipv6" {
    type        = string
    description = "External IPv6 address to advertise to LiveKit clients. If empty, Livekit will use Google's STUN servers to find it. Mostly useful for testing setups."
}

variable "turn_server_hostname" {
    type        = string
    description = "Hostname for the TURN server to advertise to clients, e.g. turn.example.com."
}


# Required secret Nomad vars:
#
#   nomad/jobs/tuwunel/oidc
#     OIDC client credentials used by Tuwunel's identity_provider config.
#     Required keys: client_id, client_secret
#
#   nomad/jobs/tuwunel/matrix-rtc
#     LiveKit API key and secret. Tuwunel signs call tokens with them, calls
#     the LiveKit API and verifies LiveKit's webhooks (native mode, there is no
#     lk-jwt-service).
#     Required keys: livekit_key, livekit_secret
#     The values must be identical to nomad/jobs/tuwunel-livekit/matrix-rtc,
#     which livekit-server reads. They are locally chosen, not issued by an
#     external service. livekit_key is a stable key id, for example "matrix".
#     livekit_secret should be a long random string, for example:
#       openssl rand -base64 48

job "tuwunel" {
    datacenters = ["RZ19", "vagrant"]
    type        = "service"

    group "homeserver" {
        count = 1

        network {
            mode = "bridge"

            port "http" {
                to = 8008
            }
        }

        restart {
            attempts = 10
            interval = "30m"
            delay    = "15s"
            mode     = "delay"
        }

        volume "tuwunel-data" {
            type            = "csi"
            source          = "tuwunel-data"
            access_mode     = "single-node-writer"
            attachment_mode = "file-system"
            read_only       = false
        }

        volume "host-ca-bundle" {
            type      = "host"
            source    = "host-ca-bundle"
            read_only = true
        }

        task "init-data" {
            driver = "docker"

            lifecycle {
                hook    = "prestart"
                sidecar = false
            }

            config {
                image   = "alpine:3.24"
                command = "sh"
                args = [
                    "-ec",
                    <<-EOF
mkdir -p /data/database /data/media
chmod 0700 /data/database
chmod 0755 /data/media
EOF
                ]
            }

            volume_mount {
                volume      = "tuwunel-data"
                destination = "/data"
                read_only   = false
            }

            resources {
                cpu    = 50
                memory = 64
            }
        }

        service {
            name     = "tuwunel-client-http"
            provider = "consul"
            port     = "http"
            tags = [
                "smartstack:hostname:${var.matrix_client_hostname}",
                "smartstack:routing:hostname",
                "smartstack:proxypath::/.well-known/matrix",
                "smartstack:proxypath::/_matrix",
                "smartstack:protocol:http",
                "smartstack:mode:http",
                "smartstack:external",
            ]

            check {
                name     = "tuwunel-client-http"
                type     = "http"
                path     = "/_tuwunel/server_version"
                interval = "15s"
                timeout  = "5s"
            }
        }


        service {
            name     = "tuwunel-client"
            provider = "consul"
            port     = "http"
            tags = [
                "smartstack:hostname:${var.matrix_client_hostname}",
                "smartstack:routing:hostname",
                "smartstack:proxypath::/.well-known/matrix",
                "smartstack:proxypath::/_matrix",
                "smartstack:proxypath::/_tuwunel",
                "smartstack:protocol:https",
                "smartstack:https-redirect",
                "smartstack:mode:http",
                "smartstack:external",
                "smartstack:outport:tcp:8448",
                "smartstack:cors:allow-origin:*",
                "smartstack:cors:allow-methods:GET,POST,PUT,DELETE,OPTIONS",
                "smartstack:cors:allow-headers:X-Requested-With,Content-Type,Authorization"
            ]

            check {
                name     = "tuwunel-client-https"
                type     = "http"
                path     = "/_tuwunel/server_version"
                interval = "15s"
                timeout  = "5s"
            }
        }

        task "server" {
            driver = "docker"

            config {
                image = "ghcr.io/matrix-construct/tuwunel:latest"
            }

            env {
                RUST_BACKTRACE = "1"
                TUWUNEL_CONFIG = "/local/tuwunel.toml"
                TZ             = "UTC"
            }

            volume_mount {
                volume      = "tuwunel-data"
                destination = "/data"
                read_only   = false
            }

            volume_mount {
                volume      = "host-ca-bundle"
                destination = "/etc/ssl/certs/ca-certificates.crt"
                read_only   = true
            }

            template {
                destination = "local/authserver-oidc-client-secret"
                change_mode = "restart"

                data = <<-EOF
{{ with nomadVar "nomad/jobs/tuwunel/oidc" }}{{ .client_secret }}{{ end }}
EOF
            }

            template {
                destination = "local/tuwunel.toml"
                change_mode = "restart"

                data = <<-EOF
[global]
server_name = "${var.matrix_server_name}"
address = "0.0.0.0"
port = 8008
database_path = "/data/database"
allow_registration = false
log = "debug"
log_to_stderr = true

allow_federation = true
federate_created_rooms = false
require_auth_for_profile_requests = true
allow_public_room_directory_over_federation = false
allow_public_room_directory_without_auth = false
allow_public_room_search_by_id = true
allow_unlisted_room_search_by_id = true
show_all_local_users_in_user_directory = false
turn_allow_guests = false
# turn_uris = [
#     "turn:${var.turn_server_hostname}:3478?transport=udp",
#     "turns:${var.turn_server_hostname}:443?transport=tcp",
# ]
lockdown_public_room_directory = true
allow_device_name_federation = false
allow_inbound_profile_lookup_federation_requests = false
allow_room_creation = true

[global.well_known]
client = "${var.matrix_client_baseurl}"
server = "${var.matrix_federation_server}"

# Tuwunel advertises [global.livekit] as "m.livekit" by itself. Element Call
# 0.28.1/0.28.2 (embedded in Element X 26.11) only recognizes "livekit". The url
# must be identical to global.livekit.url.
[[global.well_known.rtc_transports]]
type = "livekit"
url = "wss://${var.matrix_rtc_hostname}"

# users of other homeservers can watch and listen, but only publish audio and
# video when their server is listed in remote_publish_servers
[global.livekit]
url = "wss://${var.matrix_rtc_hostname}"
{{ with nomadVar "nomad/jobs/tuwunel/matrix-rtc" }}
api_key = "{{ .livekit_key }}"
api_secret = "{{ .livekit_secret }}"
{{ end }}

[[global.identity_provider]]
brand = "authserver"
name = "Authserver"
client_id = "{{ with nomadVar "nomad/jobs/tuwunel/oidc" }}{{ .client_id }}{{ end }}"
client_secret_file = "/local/authserver-oidc-client-secret"
issuer_url = "${var.issuer_url}"
scope = ["openid", "profile", "email", "username"]
trusted = true
registration = true
default = true
unique_id_fallbacks = false

[global.storage_provider.media.local]
base_path = "/data/media"
create_if_missing = true
EOF
            }

            resources {
                cpu    = 1000
                memory = 2048
            }
        }
    }

    group "element-web" {
        count = 1

        network {
            mode = "bridge"

            port "http" {
                to = 8080
            }
        }

        restart {
            attempts = 10
            interval = "30m"
            delay    = "15s"
            mode     = "delay"
        }

        service {
            name     = "tuwunel-element-web"
            provider = "consul"
            port     = "http"
            tags = [
                "smartstack:hostname:${var.matrix_element_hostname}",
                "smartstack:routing:hostname",
                "smartstack:protocol:https",
                "smartstack:https-redirect",
                "smartstack:mode:http",
                "smartstack:external",
            ]

            check {
                name     = "element-web-http"
                type     = "http"
                path     = "/config.json"
                interval = "15s"
                timeout  = "5s"
            }
        }

        task "element-web" {
            driver = "docker"

            config {
                image   = "vectorim/element-web:latest"
                ports   = ["http"]
                volumes = [
                    "local/config.json:/app/config.json:ro",
                ]
            }

            env {
                ELEMENT_WEB_PORT = "8080"
            }

            template {
                destination = "local/config.json"
                change_mode = "restart"

                data = <<-EOF
{
    "default_server_name": "${var.matrix_server_name}",
    "default_server_config": {
        "m.homeserver": {
            "base_url": "${var.matrix_client_baseurl}"
        }
    },
    "disable_custom_urls": false,
    "sso_redirect_options": {
        "immediate": true
    },
    "jitsi": {},
    "element_call": {
        "url": "https://${var.matrix_rtc_hostname}/",
        "use_exclusively": true
    },
    "show_labs_settings": true
}
EOF
            }

            resources {
                cpu    = 200
                memory = 256
            }
        }
    }
}
