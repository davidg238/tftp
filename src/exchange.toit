// Copyright 2026 Ekorau LLC.

import io
import log

import .channel
import .packets

/**
Abstract per-transfer state machine for the TFTP client and server.

Owns the wire-level state shared by both sides: the channel, the locked
  peer transfer ID (TID), the block counter, the cached frame for
  retransmission on timeout, and the retry counter. Subclasses provide the
  direction-specific frame building ($Exchange.next-frame) and packet
  handling ($Exchange.handle).

# Block-number range
TFTP block numbers are unsigned 16-bit, so a single transfer is limited to
  $MAX-BLOCK-NUM_ blocks (defined in `packets.toit`). Subclasses convert
  overflow into an appropriate TFTP error.
*/

/** Default per-receive timeout, in milliseconds. */
DEFAULT-TIMEOUT-MS_ ::= 1_000

/** Maximum retransmissions before giving up on a packet. */
MAX-TRIES_ ::= 12

/**
Maximum time to spend on a single channel send, in milliseconds.

A datagram send is normally instant, but a stalled transmit path (e.g. a
  wedged WiFi TX) could otherwise block a transfer forever, since there is no
  reply to time out against. Bounding every send lets a stalled transfer
  unwind (the send throws $DEADLINE-EXCEEDED-ERROR) so the caller can retry,
  rather than hang. Generous enough not to trip on a merely slow link.
*/
SEND-TIMEOUT-MS_ ::= 5_000

abstract class Exchange:
  channel_/PacketChannel
  logger_/log.Logger
  /**
  Locked peer transfer ID, captured from the first valid reply.

  Null until the first reply lands; once non-null, every received datagram
    must come from this address or it is rejected with TFTP error 5.
  */
  peer-tid_/Peer? := null
  /**
  Destination for outbound sends.

  Subclasses prime this with the well-known address before the first
    $send_, then $receive_ updates it to $peer-tid_ as soon as the TID is
    locked.
  */
  dest_/Peer? := null
  opcode_/int := -1
  block-num_/int := 0
  tries_/int := 0
  drained_/bool := false
  blksize_/int := DEFAULT-BLKSIZE
  cached_/ByteArray := #[]
  /** Whether $drive_ should wait for the next packet without sending a frame. */
  skip-send_/bool := false
  /** When the wait for an answer to the last frame ends, in $Time.monotonic-us. */
  deadline-us_/int := 0
  /** Options that were sent in the most recent RRQ/WRQ (client) or echoed in OACK (server). */
  requested-options_/Map? := null
  /**
  Set by $retry-or-abort_ once $MAX-TRIES_ retransmits have all timed out.

  Signals "the peer is gone" to subclasses' run methods so they can abandon
    the transfer silently rather than send an ERROR packet into the void
    (RFC 1350 implementations conventionally don't reply to a peer that has
    stopped responding). The descriptive message remains the thrown value
    so callers (in particular the client) still surface a useful error.
  */
  peer-gone_/bool := false

  constructor .channel_ .logger_:

  /**
  Returns the next outbound frame.

  Called when $tries_ is 0 (build a fresh frame) or > 0 (retransmit
    $cached_). Subclasses decide the payload based on $opcode_.
  */
  abstract next-frame -> ByteArray

  /**
  Reacts to an incoming $received packet.

  Subclasses update $opcode_, $block-num_, $tries_ and $drained_ as
    appropriate, or set $opcode_ to $EXIT to terminate the loop.
  */
  abstract handle received/Packet -> none

  /**
  Whether $source is acceptable as a peer source.

  Called from $receive_ exactly once, on the first datagram, before
    $peer-tid_ is locked. After lock, source enforcement is exact-equality
    with $peer-tid_ and this hook is not consulted. Default returns true;
    the client overrides to check that the source's IP matches the resolved
    server IP, rejecting datagrams from any other IP as part of RFC 1350
    §4 TID enforcement.
  */
  is-acceptable-source_ source/Peer -> bool:
    return true

  /** Drives the exchange to completion. */
  drive_ -> none:
    while opcode_ != EXIT:
      if skip-send_:
        skip-send_ = false
      else:
        send_ next-frame
        deadline-us_ = Time.monotonic-us + DEFAULT-TIMEOUT-MS_ * 1000
      handle receive_

  /** Sends $payload to $dest_. */
  send_ payload/ByteArray -> none:
    send-bounded_ payload --to=dest_

  /**
  Sends $payload to $to, bounded by $SEND-TIMEOUT-MS_.

  Every outbound datagram goes through here so a stalled transmit path cannot
    wedge the transfer; on timeout the send throws $DEADLINE-EXCEEDED-ERROR.
  */
  send-bounded_ payload/ByteArray --to/Peer -> none:
    with-timeout --ms=SEND-TIMEOUT-MS_:
      channel_.send payload --to=to

  /**
  Receives the next packet relevant to this transfer.

  Datagrams from end-points other than the locked $peer-tid_ are answered
    with TFTP error 5 ("Unknown transfer ID") and skipped, as required by
    RFC 1350 §4. Returns $PacketTIMEOUT if no relevant datagram arrives
    within $DEFAULT-TIMEOUT-MS_ after the last frame was sent.
  */
  receive_ -> Packet:
    while true:
      dgram/Datagram? := channel_.receive --deadline-us=deadline-us_
      if dgram == null: return PacketTIMEOUT
      if peer-tid_ == null:
        if not is-acceptable-source_ dgram.from:
          send-unknown-tid_ dgram.from
          continue
        peer-tid_ = dgram.from
        dest_ = dgram.from
      else if dgram.from != peer-tid_:
        send-unknown-tid_ dgram.from
        continue
      packet := Packet.deserialize (io.Reader dgram.bytes)
      if packet == null: continue
      return packet

  send-unknown-tid_ source/Peer -> none:
    err := PacketERROR 5 "Unknown transfer ID"
    send-bounded_ err.serialize --to=source

  retry-or-abort_ -> none:
    tries_++
    if tries_ >= MAX-TRIES_:
      opcode_ = EXIT
      peer-gone_ = true
      throw "TFTP: timed out at block $block-num_ after $MAX-TRIES_ retries"

  /**
  Forces the next outbound send to reuse $cached_ instead of building a
    fresh frame.
  */
  schedule-retransmit_ -> none:
    if tries_ == 0: tries_ = 1

  /**
  Handles an ACK for a block that isn't the current one.

  The sender must not answer a duplicate ACK of an earlier block with DATA.
    Otherwise every following block is sent twice (the "Sorcerer's Apprentice
    Syndrome", RFC 1123 §4.2.3.1). If the current block was lost, then the
    timeout triggers the retransmission. The ignored ACK doesn't extend the
    timeout, since a receiver may repeat its ACK more often than that.
  */
  handle-wrong-ack_ ack/PacketACK -> none:
    if ack.block-num < block-num_:
      skip-send_ = true
    else:
      schedule-retransmit_

  exit-error_ err/PacketERROR -> none:
    opcode_ = EXIT
    throw "TFTP: peer error $err.error-code at block $block-num_: $err.resolved-msg"

  /**
  Applies a peer's OACK to local state.

  Validates that no OACK option was returned without being requested
    (RFC 2347 §3) and that any blksize is in range and not greater than
    requested.
  */
  apply-oack_ oack/PacketOACK -> none:
    requested := requested-options_ or {:}
    oack.options.do: | name/string value/string |
      if not requested.contains name:
        throw "TFTP: peer returned unrequested option '$name'"
      if name == OPT-BLKSIZE:
        n := int.parse value
        if not MIN-BLKSIZE <= n <= MAX-BLKSIZE:
          throw "TFTP: peer negotiated blksize $n out of range"
        requested-blksize := int.parse requested[OPT-BLKSIZE]
        if n > requested-blksize:
          throw "TFTP: peer raised blksize from $requested-blksize to $n"
        blksize_ = n
      else if name == OPT-TSIZE:
        on-tsize_ (int.parse value)
      else if name == OPT-TIMEOUT:
        // Negotiated timeout is informational; the underlying receive
        // timeout is fixed at DEFAULT-TIMEOUT-MS_ for predictable retry.

  /**
  Hook called when an OACK reports a tsize value.

  Default does nothing. The client overrides to record the value for
    user inspection.
  */
  on-tsize_ value/int -> none:
