// Copyright 2026 Ekorau LLC.
// Self-contained: runs a TFTPServer task + TFTPClient in-process on an
// unprivileged port. The deterministic gate for the engine/transport refactor.
import expect show *
import host.directory
import host.file
import tftp show FilesystemStorage TFTPServer TFTPClient

PORT ::= 6969
ROOT ::= "/tmp/tftp-inproc-roundtrip"

main:
  if not file.is-directory ROOT: directory.mkdir --recursive ROOT
  storage := FilesystemStorage --root=ROOT --allow-overwrite
  server := TFTPServer --storage=storage --port=PORT
  server-task := task:: server.start
  sleep --ms=200  // Let the listen socket bind.
  try:
    client := TFTPClient --host="127.0.0.1"
    client.port = PORT
    client.open
    try:
      // Single-block string roundtrip.
      small := "hello tftp roundtrip"
      client.write-string small --filename="small.txt"
      expect-equals small (client.read-bytes "small.txt").to-string

      // Multi-block roundtrip (>512 B forces several DATA blocks).
      big := ByteArray 3000: it & 0xff
      client.write-bytes big --filename="big.bin"
      got := client.read-bytes "big.bin"
      expect-equals big.size got.size
      expect-bytes-equal big got

      print "INPROC ROUNDTRIP OK (small=$small.size B, big=$big.size B)"
    finally:
      client.close
  finally:
    server.stop
    server-task.cancel
