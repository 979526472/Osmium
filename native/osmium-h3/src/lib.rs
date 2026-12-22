use bytes::{Buf, Bytes};
use h3::client::SendRequest;
use h3_quinn::OpenStreams;
use http::{header, Request, Uri};
use quinn::{crypto::rustls::QuicClientConfig, ClientConfig, Endpoint};
use std::{
    collections::HashMap,
    ffi::{c_char, CStr},
    net::{IpAddr, SocketAddr},
    slice,
    sync::{
        atomic::{AtomicU64, Ordering},
        Arc, Mutex, OnceLock,
    },
    time::{Duration, Instant},
};
use tokio::{
    runtime::{Builder, Runtime},
    sync::{mpsc, oneshot, OwnedSemaphorePermit, Semaphore},
    time::timeout,
};

type Failure = Box<dyn std::error::Error + Send + Sync>;
type Callback = extern "C" fn(u64, i32, *const u8, usize, *mut Event);
type Sender = SendRequest<OpenStreams, Bytes>;
pub struct Event {
    data: Bytes,
    _permit: OwnedSemaphorePermit,
}
struct Upload(Bytes, u64, OwnedSemaphorePermit);
struct Channel {
    tx: mpsc::Sender<Upload>,
    budget: Arc<Semaphore>,
    _cancel: oneshot::Sender<()>,
}
struct Settings {
    url: Uri,
    address: Option<IpAddr>,
    version: String,
    ticket: String,
    callback: Callback,
}
static RUNTIME: OnceLock<Option<Runtime>> = OnceLock::new();
static CHANNELS: OnceLock<Mutex<HashMap<u64, Channel>>> = OnceLock::new();
static RETRY: OnceLock<Mutex<HashMap<String, Instant>>> = OnceLock::new();
static NEXT: AtomicU64 = AtomicU64::new(1);

fn channels() -> &'static Mutex<HashMap<u64, Channel>> {
    CHANNELS.get_or_init(Default::default)
}

fn runtime() -> Option<&'static Runtime> {
    RUNTIME
        .get_or_init(|| {
            Builder::new_multi_thread()
                .worker_threads(2)
                .enable_all()
                .build()
                .ok()
        })
        .as_ref()
}

fn config() -> Result<ClientConfig, Failure> {
    let roots = rustls::RootCertStore::from_iter(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
    let mut tls = rustls::ClientConfig::builder_with_protocol_versions(&[&rustls::version::TLS13])
        .with_root_certificates(roots)
        .with_no_client_auth();
    tls.alpn_protocols = vec![b"h3".to_vec()];
    let mut cfg = ClientConfig::new(Arc::new(QuicClientConfig::try_from(tls)?));
    let mut transport = quinn::TransportConfig::default();
    transport.max_idle_timeout(Some(Duration::from_secs(25).try_into()?));
    cfg.transport_config(Arc::new(transport));
    Ok(cfg)
}

async fn dial(s: &Settings) -> Result<(Endpoint, quinn::Connection), Failure> {
    let host = s.url.host().ok_or("host")?.trim_matches(['[', ']']);
    let port = s.url.port_u16().unwrap_or(443);
    let addr = if let Some(ip) = s.address {
        SocketAddr::new(ip, port)
    } else {
        let addresses: Vec<_> = tokio::net::lookup_host((host, port)).await?.collect();
        addresses
            .iter()
            .find(|ip| ip.is_ipv4())
            .or_else(|| addresses.first())
            .copied()
            .ok_or("address")?
    };
    let mut endpoint = Endpoint::client(
        if addr.is_ipv4() {
            "0.0.0.0:0"
        } else {
            "[::]:0"
        }
        .parse()?,
    )?;
    endpoint.set_default_client_config(config()?);
    let conn = endpoint.connect(addr, host)?.await?;
    Ok((endpoint, conn))
}

async fn upload(
    s: &Settings,
    mut sender: Sender,
    key: &str,
    mut rx: mpsc::Receiver<Upload>,
) -> Result<(), Failure> {
    let post = || Request::post(s.url.clone()).header("x-osmium-channel", key);
    if s.version.is_empty() {
        let mut stream = sender
            .send_request(
                post()
                    .header("x-osmium-stream", "1")
                    .header(header::CONTENT_TYPE, "application/octet-stream")
                    .body(())?,
            )
            .await?;
        stream.send_data(Bytes::from_static(&[0; 4])).await?;
        while let Some(Upload(bytes, _, _permit)) = rx.recv().await {
            timeout(Duration::from_secs(8), stream.send_data(bytes)).await??;
        }
    } else {
        let mut sequence = 0u64;
        while let Some(Upload(bytes, ack, _permit)) = rx.recv().await {
            sequence += 1;
            timeout(Duration::from_secs(8), async {
                let req = post()
                    .header("x-client-version", &s.version)
                    .header("x-osmium-ack", ack)
                    .header("x-osmium-seq", sequence)
                    .header(header::CONTENT_TYPE, "application/json")
                    .header(header::CONTENT_LENGTH, bytes.len())
                    .body(())?;
                let mut stream = sender.send_request(req).await?;
                stream.send_data(bytes).await?;
                stream.finish().await?;
                if stream.recv_response().await?.status() != 204 {
                    return Err::<(), Failure>("signal response".into());
                }
                Ok(())
            })
            .await??;
        }
    }
    Ok(())
}

async fn run(id: u64, s: &Settings, rx: mpsc::Receiver<Upload>) -> Result<(), Failure> {
    let origin = s.url.authority().ok_or("authority")?.as_str().to_owned();
    let retry = RETRY.get_or_init(Default::default);
    if retry
        .lock()
        .unwrap()
        .get(&origin)
        .is_some_and(|until| *until > Instant::now())
    {
        return Err("cooldown".into());
    }
    let (_endpoint, conn) = match timeout(Duration::from_millis(450), dial(s)).await {
        Ok(Ok(pair)) => pair,
        _ => {
            let mut entries = retry.lock().unwrap();
            entries.retain(|_, until| *until > Instant::now());
            if entries.len() < 128 {
                entries.insert(origin, Instant::now() + Duration::from_secs(120));
            }
            return Err("unavailable".into());
        }
    };
    let (mut driver, mut sender) = h3::client::new(h3_quinn::Connection::new(conn.clone())).await?;
    let drive = std::future::poll_fn(|cx| driver.poll_close(cx));
    let serving = async {
        let signal = !s.version.is_empty();
        let get = Request::get(s.url.clone());
        let request = if signal {
            get.header("x-client-version", &s.version)
        } else {
            get.header(header::AUTHORIZATION, format!("Bearer {}", s.ticket))
        }
        .body(())?;
        let (mut stream, key) = timeout(Duration::from_secs(3), async {
            let mut stream = sender.send_request(request).await?;
            stream.finish().await?;
            let res = stream.recv_response().await?;
            let mime = res
                .headers()
                .get(header::CONTENT_TYPE)
                .ok_or("content")?
                .to_str()?
                .split(';')
                .next();
            let expected = if signal {
                "text/event-stream"
            } else {
                "application/octet-stream"
            };
            if res.status() != 200 || mime != Some(expected) {
                return Err::<_, Failure>("rejected".into());
            }
            let key = res
                .headers()
                .get("x-osmium-channel")
                .ok_or("key")?
                .to_str()?;
            if key.len() != 64 || !key.bytes().all(|c| c.is_ascii_hexdigit()) {
                return Err("key".into());
            }
            Ok((stream, key.to_owned()))
        })
        .await??;
        (s.callback)(id, 1, std::ptr::null(), 0, std::ptr::null_mut());
        let receive = async {
            let budget = Arc::new(Semaphore::new(4 * 1024 * 1024));
            while let Some(mut buf) = stream.recv_data().await? {
                let len = buf.remaining();
                if len == 0 {
                    continue;
                }
                if len > 2097152 {
                    return Err::<(), Failure>("frame".into());
                }
                let permit = budget.clone().acquire_many_owned(len as u32).await?;
                let event = Box::new(Event {
                    data: buf.copy_to_bytes(len),
                    _permit: permit,
                });
                let ptr = event.data.as_ptr();
                (s.callback)(id, 2, ptr, len, Box::into_raw(event));
            }
            Ok(())
        };
        tokio::select! {
            result=upload(s,sender,&key,rx)=>result,
            result=receive=>result,
        }
    };
    let result = tokio::select! {
        _=drive=>Err("closed".into()),
        result=serving=>result,
    };
    conn.close(0u32.into(), b"");
    result
}

#[no_mangle]
pub unsafe extern "C" fn osmium_h3_open(
    url: *const c_char,
    ip: *const c_char,
    version: *const c_char,
    ticket: *const c_char,
    callback: Callback,
) -> u64 {
    let Some(rt) = runtime() else { return 0 };
    let read = |p: *const c_char| {
        if p.is_null() {
            String::new()
        } else {
            CStr::from_ptr(p).to_string_lossy().into_owned()
        }
    };
    let Ok(url) = read(url).parse::<Uri>() else {
        return 0;
    };
    if url.scheme_str() != Some("https") || url.authority().is_none_or(|v| v.as_str().contains('@'))
    {
        return 0;
    }
    let ip = read(ip);
    let address = if ip.is_empty() {
        None
    } else if let Ok(value) = ip.parse() {
        Some(value)
    } else {
        return 0;
    };
    let settings = Settings {
        url,
        address,
        version: read(version),
        ticket: read(ticket),
        callback,
    };
    if settings.version.is_empty() == settings.ticket.is_empty() {
        return 0;
    }
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    let (tx, rx) = mpsc::channel(1024);
    let (cancel, done) = oneshot::channel();
    channels().lock().unwrap().insert(
        id,
        Channel {
            tx,
            budget: Arc::new(Semaphore::new(2097152)),
            _cancel: cancel,
        },
    );
    rt.spawn(async move {
        tokio::select! {_=done=>(),_=run(id,&settings,rx)=>()}
        channels().lock().unwrap().remove(&id);
        (callback)(id, 0, std::ptr::null(), 0, std::ptr::null_mut());
    });
    id
}

#[no_mangle]
pub unsafe extern "C" fn osmium_h3_send(id: u64, data: *const u8, len: usize, ack: u64) -> i32 {
    if data.is_null() || len == 0 || len > 262144 {
        return 0;
    }
    let table = channels().lock().unwrap();
    let Some(channel) = table.get(&id) else {
        return 0;
    };
    let Ok(permit) = channel.budget.clone().try_acquire_many_owned(len as u32) else {
        return 0;
    };
    let bytes = Bytes::copy_from_slice(slice::from_raw_parts(data, len));
    i32::from(channel.tx.try_send(Upload(bytes, ack, permit)).is_ok())
}

#[no_mangle]
pub extern "C" fn osmium_h3_close(id: u64) {
    channels().lock().unwrap().remove(&id);
}

#[no_mangle]
pub unsafe extern "C" fn osmium_h3_release(ptr: *mut Event) {
    if !ptr.is_null() {
        drop(Box::from_raw(ptr))
    }
}
