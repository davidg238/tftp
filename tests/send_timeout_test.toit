// Copyright 2026 Ekorau LLC.
// Containment test for davidg238/tftp#5 (problem B, the non-recovering hang):
// a wedged transmit must not block a transfer forever. The engine bounds every
// channel send with a deadline, so a stalled TX self-recovers (the send throws,
// the transfer unwinds, the consumer can retry) instead of wedging.
import expect show *
import host.directory
import host.file
import log
import net
import tftp show Datagram FilesystemStorage PacketChannel PacketRRQ Peer ServerExchange UdpPeer

ROOT ::= "/tmp/tftp-send-timeout"

// A channel whose FIRST send wedges (as a stalled WiFi TX would); later sends
// succeed instantly. receive never delivers anything. Without a send deadline,
// driving a transfer over this channel hangs forever on the first frame.
class WedgeFirstSendChannel implements PacketChannel:
  sends/int := 0

  send bytes/ByteArray --to/Peer -> none:
    sends++
    if sends == 1: sleep --ms=60_000  // simulate a wedged transmit

  receive --deadline-us/int -> Datagram?:
    return null

  close -> none:

// Records whether the completion event fired and with what ok flag.
class WatchedStorage extends FilesystemStorage:
  completed/bool := false
  ok/bool? := null

  constructor --root/string:
    super --root=root --allow-overwrite

  on-transfer-complete --op/int --resource/string --peer/Peer --bytes/int --ok/bool -> none:
    completed = true
    this.ok = ok

main:
  if not file.is-directory ROOT: directory.mkdir --recursive ROOT
  file.write-contents "send-timeout-payload" --path="$ROOT/x.txt"
  storage := WatchedStorage --root=ROOT
  initial := PacketRRQ "x.txt" "octet" --options={:}
  source := UdpPeer (net.SocketAddress (net.IpAddress.parse "127.0.0.1") 5777)
  chan := WedgeFirstSendChannel
  // ServerExchange is exported and constructible directly (see
  // transfer_complete_test); drive it over the wedging channel.
  exchange := ServerExchange initial source storage chan log.default

  start := Time.monotonic-us
  // Safety net so a regression (no send deadline) fails fast instead of
  // hanging the whole suite on the 60s wedge.
  catch: with-timeout --ms=15_000: exchange.run
  elapsed-ms := (Time.monotonic-us - start) / 1000
  print "run returned after $(elapsed-ms)ms (chan.sends=$chan.sends, completed=$storage.completed, ok=$storage.ok)"

  // A bounded send unwinds the transfer well before the 60s wedge elapses.
  expect elapsed-ms < 10_000
  expect storage.completed
  expect-equals false storage.ok
  print "SEND TIMEOUT CONTAINMENT OK"
