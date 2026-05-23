// Copyright 2026 Ekorau LLC.

import net
import net.udp

/**
An opaque transport peer.

The TFTP engine needs only to compare peers (RFC 1350 §4 transfer-ID
  enforcement) and hand one back to $PacketChannel.send. Concrete transports
  (UDP here; Thread/ESPnow later) provide their own address-bearing subclass.
*/
interface Peer:
  /** Whether $other denotes the same peer. */
  operator == other/Peer -> bool
  /** A hash consistent with $==. */
  hash-code -> int

/** A datagram received from a $Peer. */
class Datagram:
  bytes/ByteArray
  from/Peer
  constructor .bytes .from:

/**
A bidirectional, datagram-oriented channel beneath the TFTP engine.

Receive is a blocking pull (recvfrom semantics). Implementations own the wire:
  $UdpChannel here; Thread/ESPnow/serial channels reuse this interface.
*/
interface PacketChannel:
  /** Sends $bytes to $to. */
  send bytes/ByteArray --to/Peer -> none
  /**
  Receives the next datagram, blocking until one arrives or $deadline-us
    (an absolute $Time.monotonic-us value) passes. Returns null on timeout.
  */
  receive --deadline-us/int -> Datagram?
  /** Closes the underlying wire. */
  close -> none

/** A $Peer wrapping a UDP endpoint. */
class UdpPeer implements Peer:
  socket-address/net.SocketAddress

  constructor .socket-address:

  /** The peer's IP, used by the UDP client's source-acceptance check. */
  ip -> net.IpAddress: return socket-address.ip

  operator == other/Peer -> bool:
    return other is UdpPeer and (other as UdpPeer).socket-address == socket-address

  hash-code -> int: return socket-address.hash-code

  /** Returns a human-readable address string, delegating to the underlying socket address. */
  stringify -> string: return socket-address.stringify

/** A $PacketChannel over a UDP socket the caller owns. */
class UdpChannel implements PacketChannel:
  socket_/udp.Socket

  constructor .socket_:

  send bytes/ByteArray --to/Peer -> none:
    if to is not UdpPeer: throw "UdpChannel requires a UdpPeer"
    socket_.send (udp.Datagram bytes (to as UdpPeer).socket-address)

  receive --deadline-us/int -> Datagram?:
    remaining-us := deadline-us - Time.monotonic-us
    if remaining-us <= 0: return null
    msg/udp.Datagram? := null
    err := catch:
      with-timeout --us=remaining-us:
        msg = socket_.receive
    if err == DEADLINE-EXCEEDED-ERROR or msg == null:
      return null
    if err != null: throw err
    return Datagram msg.data (UdpPeer msg.address)

  close -> none:
    socket_.close
