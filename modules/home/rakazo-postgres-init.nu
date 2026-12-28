#!/usr/bin/env nu

# Initialize a local Rakazo PostgreSQL cluster once. The temporary server used
# to create the database listens on the same loopback address and port that the
# persistent service will use, then stops cleanly before the service starts.

def fail [message: string] {
  error make { msg: $message }
}

def main [
  state_dir: string
  pg_bin: string
  port: int
  owner: string
  database: string
] {
  let data_dir = ($state_dir | path join "postgres")
  let socket_dir = ($state_dir | path join "postgres-run")

  if not ($state_dir | path exists) { mkdir $state_dir }
  if not ($socket_dir | path exists) { mkdir $socket_dir }
  if ($data_dir | path join "PG_VERSION" | path exists) { return }

  mkdir $data_dir
  let initdb = (run-external ($pg_bin | path join "initdb")
    "-D" $data_dir
    "-U" $owner
    "--auth=trust"
    "--encoding=UTF8"
    "--locale=C"
    | complete)
  if $initdb.exit_code != 0 {
    fail $"initdb failed: ($initdb.stderr)"
  }

  let log_file = ($state_dir | path join "postgres-init.log")
  let options = $"-h 127.0.0.1 -p ($port) -k ($socket_dir)"
  let start = (run-external ($pg_bin | path join "pg_ctl")
    "-D" $data_dir
    "-l" $log_file
    "-o" $options
    "-w" "start"
    | complete)
  if $start.exit_code != 0 {
    fail $"starting temporary PostgreSQL failed: ($start.stderr)"
  }

  let created = (run-external ($pg_bin | path join "createdb")
    "-h" "127.0.0.1"
    "-p" ($port | into string)
    "-U" $owner
    $database
    | complete)
  let stop = (run-external ($pg_bin | path join "pg_ctl")
    "-D" $data_dir
    "-m" "fast"
    "-w" "stop"
    | complete)
  if $created.exit_code != 0 {
    fail $"createdb failed: ($created.stderr)"
  }
  if $stop.exit_code != 0 {
    fail $"stopping temporary PostgreSQL failed: ($stop.stderr)"
  }
}
