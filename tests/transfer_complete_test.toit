// Copyright 2026 Ekorau LLC.
import expect show *
import io
import net
import tftp show RRQ Request Storage UdpPeer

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
  print "transfer_complete_test (storage-level) OK"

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
