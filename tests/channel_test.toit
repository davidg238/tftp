// Copyright 2026 Ekorau LLC.
import expect show *
import net
import tftp show Datagram Peer UdpChannel UdpPeer

main:
  test-udp-peer-equality
  test-udp-channel-roundtrip
  test-udp-channel-timeout
  print "channel_test OK"

test-udp-peer-equality:
  a := UdpPeer (net.SocketAddress (net.IpAddress.parse "127.0.0.1") 6969)
  b := UdpPeer (net.SocketAddress (net.IpAddress.parse "127.0.0.1") 6969)
  c := UdpPeer (net.SocketAddress (net.IpAddress.parse "127.0.0.1") 7000)
  expect (a == b)
  expect-equals a.hash-code b.hash-code
  expect (not a == c)

test-udp-channel-roundtrip:
  network := net.open
  rx := network.udp-open --port=6971   // Fixed unprivileged port (loopback proven in Task 1).
  tx := network.udp-open
  try:
    rx-peer := UdpPeer (net.SocketAddress (net.IpAddress.parse "127.0.0.1") 6971)
    (UdpChannel tx).send #[1, 2, 3] --to=rx-peer
    dgram/Datagram? := (UdpChannel rx).receive --deadline-us=(Time.monotonic-us + 1_000_000)
    expect (dgram != null)
    expect (#[1, 2, 3] == dgram.bytes)
    expect (dgram.from is UdpPeer)
  finally:
    rx.close
    tx.close
    network.close

test-udp-channel-timeout:
  network := net.open
  s := network.udp-open
  try:
    dgram := (UdpChannel s).receive --deadline-us=(Time.monotonic-us + 50_000)
    expect (dgram == null)
  finally:
    s.close
    network.close
