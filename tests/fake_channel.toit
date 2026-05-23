// Copyright 2026 Ekorau LLC.
import tftp show Datagram PacketChannel Peer

/**
A scripted $PacketChannel for deterministic engine tests.

$inbound is a queue of datagrams handed to the engine in order; when empty,
  $receive returns null (timeout) immediately, so retry/abort paths run fast
  with no real waiting. Every $send is appended to $sent.
*/
class FakeChannel implements PacketChannel:
  inbound/List   // of Datagram
  sent/List := []  // of ByteArray
  closed/bool := false

  constructor --.inbound=[]:

  send bytes/ByteArray --to/Peer -> none:
    sent.add bytes

  receive --deadline-us/int -> Datagram?:
    if inbound.is-empty: return null
    return inbound.remove-last  // inbound is built reversed by the caller.

  close -> none:
    closed = true
