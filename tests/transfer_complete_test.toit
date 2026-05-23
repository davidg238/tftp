// Copyright 2026 Ekorau LLC.
import expect show *
import io
import net
import host.directory
import host.file
import log
import monitor
import .fake_channel
import tftp show FilesystemStorage PacketRRQ Peer RRQ Request ServerExchange Storage TFTPServer TFTPClient UdpPeer WRQ

// A minimal Storage that records the Request handed to exists. reader-for /
// writer-for are never invoked by the storage-level tests (they throw to make
// that explicit); on-transfer-complete uses the abstract default no-op.
class RecordingStorage extends Storage:
  last-req/Request? := null

  exists name/string --req/Request?=null -> bool:
    last-req = req
    return true
  size name/string --req/Request?=null -> int?: return null
  reader-for name/string --req/Request?=null -> io.CloseableReader: throw "unused"
  writer-for name/string --req/Request?=null --tsize-hint/int?=null -> io.CloseableWriter: throw "unused"

main:
  test-request-fields
  test-default-on-complete-is-noop
  test-rrq-success
  test-wrq-success
  test-abort-ok-false
  print "transfer_complete_test OK"

test-request-fields:
  peer := UdpPeer (net.SocketAddress (net.IpAddress.parse "127.0.0.1") 5000)
  req := Request --peer=peer --raw-path="commands?id=abc"
  s := RecordingStorage
  s.exists "commands" --req=req
  expect-equals "commands?id=abc" s.last-req.raw-path
  expect (s.last-req.peer == peer)

test-default-on-complete-is-noop:
  // The inherited default must be callable without an override.
  s := RecordingStorage
  s.on-transfer-complete --op=RRQ --resource="x" --peer=(UdpPeer (net.SocketAddress (net.IpAddress.parse "127.0.0.1") 1)) --bytes=0 --ok=true

PORT ::= 6970
ROOT ::= "/tmp/tftp-xfer-complete"

// A real FilesystemStorage that records the Request seen on reader-for and the
// completion event. The Latch lets the main task wait for the server-side
// event, which fires slightly after the client call returns.
class WatchedStorage extends FilesystemStorage:
  op/int? := null
  resource/string? := null
  ok/bool? := null
  bytes/int? := null
  req-path/string? := null
  signal/monitor.Latch := monitor.Latch

  constructor --root/string: super --root=root --allow-overwrite

  reader-for name/string --req/Request?=null -> io.CloseableReader:
    if req: req-path = req.raw-path
    return super name --req=req

  on-transfer-complete --op/int --resource/string --peer/Peer --bytes/int --ok/bool -> none:
    this.op = op
    this.resource = resource
    this.ok = ok
    this.bytes = bytes
    signal.set true

test-rrq-success:
  if not file.is-directory ROOT: directory.mkdir --recursive ROOT
  file.write-contents "rrq-payload-bytes" --path="$ROOT/r.txt"
  storage := WatchedStorage --root=ROOT
  server := TFTPServer --storage=storage --port=PORT
  t := task:: server.start
  sleep --ms=200
  try:
    client := TFTPClient --host="127.0.0.1"
    client.port = PORT
    client.open
    try:
      client.read-bytes "r.txt"
    finally:
      client.close
    storage.signal.get  // Wait for the server-side completion event.
    expect-equals RRQ storage.op
    expect-equals "r.txt" storage.resource
    expect-equals "r.txt" storage.req-path
    expect storage.ok
    expect (storage.bytes > 0)
  finally:
    server.stop
    t.cancel

test-wrq-success:
  if not file.is-directory ROOT: directory.mkdir --recursive ROOT
  storage := WatchedStorage --root=ROOT
  server := TFTPServer --storage=storage --port=(PORT + 1)
  t := task:: server.start
  sleep --ms=200
  try:
    client := TFTPClient --host="127.0.0.1"
    client.port = PORT + 1
    client.open
    try:
      client.write-string "written-bytes" --filename="w.txt"
    finally:
      client.close
    storage.signal.get
    expect-equals WRQ storage.op
    expect-equals "w.txt" storage.resource
    expect storage.ok
  finally:
    server.stop
    t.cancel

test-abort-ok-false:
  // Drive a ServerExchange directly with a FakeChannel that delivers nothing
  // after the initial RRQ, so every retransmit times out instantly -> abort.
  // The event must still fire, with ok=false.
  if not file.is-directory ROOT: directory.mkdir --recursive ROOT
  file.write-contents "abort-payload" --path="$ROOT/x.txt"
  storage := WatchedStorage --root=ROOT
  initial := PacketRRQ "x.txt" "octet" --options={:}
  source := net.SocketAddress (net.IpAddress.parse "127.0.0.1") 5555
  chan := FakeChannel --inbound=[]  // every receive returns null immediately.
  exchange := ServerExchange initial (UdpPeer source) storage chan log.default
  exchange.run
  expect-equals false storage.ok
  expect-equals RRQ storage.op
