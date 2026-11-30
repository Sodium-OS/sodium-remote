// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
//! Connection limits over real sockets: what a WebSocket holds while it is open, and
//! what happens to a peer that stops reading.

mod common;

use std::net::SocketAddr;
use std::time::Duration;

use common::{Dev, new_key, temp_dir};
use futures_util::{SinkExt, StreamExt};
use remote_rendezvous::proto::Role;
use remote_rendezvous::{Config, Hub, server};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpSocket, TcpStream};
use tokio::time::{Instant, sleep, timeout};
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::{client_async, connect_async};

/// The server's per-address connection limit.
const PER_IP: usize = 256;

async fn start(tag: &str) -> (SocketAddr, std::path::PathBuf) {
    start_cfg(tag, |_| {}).await
}

async fn start_cfg(tag: &str, tweak: impl FnOnce(&mut Config)) -> (SocketAddr, std::path::PathBuf) {
    let mut cfg = Config::new(
        "test.local",
        temp_dir(tag),
        b"test-secret-test-secret-test-secret".to_vec(),
    );
    tweak(&mut cfg);
    let dir = cfg.state_dir.clone();
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(server::serve(
        listener,
        None,
        server::router(Hub::new(cfg).unwrap()),
        std::future::pending(),
    ));
    (addr, dir)
}

/// Whether the server answers a health check on a new connection.
async fn healthy(addr: SocketAddr) -> bool {
    let mut tcp = TcpStream::connect(addr).await.unwrap();
    let _ = tcp
        .write_all(b"GET /healthz HTTP/1.1\r\nHost: x\r\n\r\n")
        .await;
    let mut got = Vec::new();
    let _ = timeout(Duration::from_secs(5), tcp.read_to_end(&mut got)).await;
    got.starts_with(b"HTTP/1.1 200")
}

#[tokio::test]
async fn an_open_websocket_keeps_its_connection_slot() {
    let (addr, dir) = start("conns-slot").await;
    let url = format!("ws://{addr}/remote");
    // 20 WebSockets (within the connection rate limit) and idle connections for the rest.
    let mut sockets = Vec::new();
    for _ in 0..20 {
        sockets.push(connect_async(&url).await.unwrap().0);
    }
    let mut idle = Vec::new();
    for _ in 20..PER_IP {
        idle.push(TcpStream::connect(addr).await.unwrap());
    }
    assert!(!healthy(addr).await, "the address is at its limit");
    drop(sockets);
    sleep(Duration::from_millis(200)).await;
    assert!(healthy(addr).await, "a closed WebSocket frees its slot");
    let _ = std::fs::remove_dir_all(dir);
}

#[tokio::test]
async fn behind_a_trusted_proxy_each_client_has_its_own_limit() {
    let (addr, dir) = start_cfg("conns-proxy", |c| {
        c.trusted_proxies = vec!["127.0.0.1".parse().unwrap()];
    })
    .await;
    let url = format!("ws://{addr}/remote");
    // More WebSockets through the proxy than one address may hold, each for its own client.
    let mut sockets = Vec::new();
    for i in 0..=PER_IP {
        let mut req = url.as_str().into_client_request().unwrap();
        let ip = format!("203.0.113.{}", i + 1);
        req.headers_mut().insert("x-real-ip", ip.parse().unwrap());
        sockets.push(connect_async(req).await.unwrap().0);
    }
    assert!(healthy(addr).await, "the proxy's own address has room");
    let _ = std::fs::remove_dir_all(dir);
}

#[tokio::test]
async fn a_peer_that_stops_reading_is_closed() {
    let (addr, dir) = start("conns-stall").await;
    let sock = TcpSocket::new_v4().unwrap();
    sock.set_recv_buffer_size(4096).unwrap();
    let tcp = sock.connect(addr).await.unwrap();
    let (ws, _) = client_async(format!("ws://{addr}/remote"), tcp)
        .await
        .unwrap();
    let (dev, ok) = Dev::auth(ws, new_key(), Role::Client).await;
    assert_eq!(ok["t"], "auth_ok", "{ok}");
    let mut ws = dev.into_ws();

    // Ask without reading until the server can't write its replies and stops reading too.
    let started = Instant::now();
    for id in 1u64.. {
        let req = format!(r#"{{"t":"presence","id":{id},"hosts":[]}}"#);
        if timeout(Duration::from_secs(1), ws.send(Message::Text(req.into())))
            .await
            .is_err()
        {
            break;
        }
        assert!(
            started.elapsed() < Duration::from_secs(60),
            "the server kept reading"
        );
    }

    // After the write timeout the server gives up: what is queued drains, then the stream ends.
    sleep(Duration::from_secs(12)).await;
    let ended = timeout(Duration::from_secs(10), async {
        while let Some(Ok(msg)) = ws.next().await {
            if msg.is_close() {
                break;
            }
        }
    })
    .await;
    assert!(ended.is_ok(), "the connection stayed open");
    let _ = std::fs::remove_dir_all(dir);
}
