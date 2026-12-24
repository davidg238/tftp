// Copyright 2026 Ekorau LLC.
// A duplicate ACK must not trigger the retransmission of DATA. Otherwise all
// blocks that follow are sent twice (RFC 1123, section 4.2.3.1).
import expect show *
import io
import log
import monitor
import net
import net.udp
import .fake_channel
import tftp show ACK DATA Datagram Packet PacketACK PacketDATA PacketRRQ PacketWRQ Peer Request ServerExchange Storage TFTPClient UdpPeer

BLOCKS ::= 5
// The last block is empty.
CONTENT ::= ByteArray (BLOCKS - 1) * 512: it & 0xff

main:
  test-server
  test-client
  test-lost-data
  print "duplicate_ack_test OK"

class MemoryStorage extends Storage:
  exists name/string --req/Request?=null -> bool: return true
  size name/string --req/Request?=null -> int?: return null
  reader-for name/string --req/Request?=null -> io.CloseableReader: return MemoryReader
  writer-for name/string --req/Request?=null --tsize-hint/int?=null -> io.CloseableWriter: throw "unused"

class MemoryReader extends io.CloseableReader:
  done_/bool := false
  read_ -> ByteArray?:
    if done_: return null
    done_ = true
    return CONTENT
  close_ -> none:

data-blocks frames/List -> List:
  packets := frames.map: Packet.deserialize (io.Reader it)
  return (packets.filter: it is PacketDATA).map: (it as PacketDATA).block-num

test-server:
  peer := UdpPeer (net.SocketAddress (net.IpAddress.parse "127.0.0.1") 5000)
  acks := [1, 1, 2, 3, 4, 5]
  channel := FakeChannel
      --inbound=(List acks.size: Datagram (PacketACK acks[acks.size - 1 - it]).serialize peer)
  exchange := ServerExchange (PacketRRQ "foo" "octet") peer MemoryStorage channel log.default
  exchange.run
  expect-equals [1, 2, 3, 4, 5] (data-blocks channel.sent)

test-client:
  network := net.open
  socket := network.udp-open --port=6973
  received := []
  done := monitor.Latch
  task::
    // A server that sends one ACK twice.
    while true:
      message := socket.receive
      received.add message.data
      packet := Packet.deserialize (io.Reader message.data)
      block := packet is PacketDATA ? (packet as PacketDATA).block-num : 0
      ack := udp.Datagram (PacketACK block).serialize message.address
      socket.send ack
      if block == 1 and received.size == 2: socket.send ack
      if block == BLOCKS: break
    sleep --ms=50
    done.set true
  client := TFTPClient --host="127.0.0.1"
  client.port = 6973
  client.open
  expect-equals CONTENT.size (client.write-bytes CONTENT --filename="foo")
  done.get
  client.close
  socket.close
  expect-equals [1, 2, 3, 4, 5] (data-blocks received)

test-lost-data:
  // A receiver that repeats its ACK more often than the timeout of the sender
  // must not keep the sender from sending a lost block again.
  network := net.open
  socket := network.udp-open --port=6974
  received := []
  server := task --background::
    ack/udp.Datagram? := null
    while true:
      message/udp.Datagram? := null
      catch --unwind=(: it != DEADLINE-EXCEEDED-ERROR):
        with-timeout --ms=300: message = socket.receive
      if not message:
        if ack: socket.send ack
        continue
      received.add message.data
      packet := Packet.deserialize (io.Reader message.data)
      block := packet is PacketDATA ? (packet as PacketDATA).block-num : 0
      // The first copy of block 2 is lost.
      if block == 2 and ((data-blocks received).filter: it == 2).size == 1: continue
      ack = udp.Datagram (PacketACK block).serialize message.address
      socket.send ack
  client := TFTPClient --host="127.0.0.1"
  client.port = 6974
  client.open
  with-timeout --ms=5_000:
    expect-equals CONTENT.size (client.write-bytes CONTENT --filename="foo")
  client.close
  server.cancel
  socket.close
  expect-equals [1, 2, 2, 3, 4, 5] (data-blocks received)
