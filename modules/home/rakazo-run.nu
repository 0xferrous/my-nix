#!/usr/bin/env nu

# Build the per-service environment for Rakazo and exec the packaged service
# wrapper. Operational settings come from module options as defaults so env
# file overrides (provider keys, model settings) remain effective.

def fail [message: string] {
  error make { msg: $message }
}

def main [
  role: string
  package_bin_dir: string
  state_dir: string
  api_host: string
  api_port: int
  web_host: string
  web_port: int
  postgres_enable: bool
  postgres_host: string
  postgres_port: int
  postgres_owner: string
  postgres_database: string
  sandbox_provider: string
  allowed_hosts: string
] {
  let web_origin = $"http://127.0.0.1:($web_port)"

  mut defaults = {
    "NODE_ENV": "production"
    "CONTENT_ENCRYPTION": "on"
    "SECRET_STORE": "encrypted"
    "AGENT_RUNTIME": "pi"
    "WAKEUP_DRIVER": "graphile"
    "RAKAZO_ENV_FILE": "none"
    "RAKAZO_HOST": "localhost"
    "DATA_DIR": ($state_dir | path join "data")
    "SANDBOX_PROVIDER": $sandbox_provider
    "API_HOST": $api_host
    "API_PORT": ($api_port | into string)
    "WEB_HOST": $web_host
    "WEB_PORT": ($web_port | into string)
    "API_PROXY_TARGET": $"http://127.0.0.1:($api_port)"
    "BETTER_AUTH_URL": $web_origin
    "WEB_ORIGIN": $web_origin
    "API_URL": $web_origin
    "SIGNUPS_ENABLED": "true"
  }

  if ($allowed_hosts | is-not-empty) {
    $defaults = ($defaults | insert "RAKAZO_ALLOWED_HOSTS" $allowed_hosts)
  }

  if $postgres_enable {
    let app_password = ($env | get -o RAKAZO_APP_PASSWORD)
    if ($app_password == null) or (($app_password | str trim) == "") {
      fail "RAKAZO_APP_PASSWORD is required when the local PostgreSQL service is enabled"
    }
    $defaults = ($defaults | insert "DATABASE_URL" $"postgres://rakazo_app:($app_password)@($postgres_host):($postgres_port)/($postgres_database)")
    $defaults = ($defaults | insert "DATABASE_MIGRATION_URL" $"postgres://($postgres_owner)@($postgres_host):($postgres_port)/($postgres_database)")
  }

  let resolved = $defaults
  let missing = (
    $resolved
    | columns
    | where {|name|
      let current = ($env | get -o $name)
      ($current == null) or (($current | into string | str trim) == "")
    }
    | reduce -f {} {|name, acc| $acc | insert $name ($resolved | get $name)}
  )
  load-env $missing

  let command = match $role {
    "api" => "rakazo-api"
    "worker" => "rakazo-worker"
    "web" => "rakazo-web"
    "migrate" => "rakazo-migrate"
    _ => (fail $"unknown Rakazo role: ($role)")
  }

  exec ($package_bin_dir | path join $command)
}
