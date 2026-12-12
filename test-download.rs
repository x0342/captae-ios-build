
/// 使用真实的 iOS 队列和本机 HTTP 服务。第二个链接的 HEAD 像图片，GET 却返回过期页。
#[test]
fn web_media_downloads_extensionless_png_and_rejects_html() {
    use std::io::{BufRead, BufReader};

    // 1 × 1 RGB PNG
    const PNG: &[u8] = &[
        137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0, 1,
        8, 2, 0, 0, 0, 144, 119, 83, 222, 0, 0, 0, 12, 73, 68, 65, 84, 120, 156, 99, 208, 232,
        249, 0, 0, 2, 132, 1, 165, 199, 97, 208, 243, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
    ];
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    let page = format!("{base}/post/42");
    let (sent, received) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        for connection in listener.incoming().take(12) {
            let mut stream = connection.unwrap();
            stream.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
            let mut lines = BufReader::new(&stream).lines();
            let request = lines.next().unwrap().unwrap();
            for line in lines {
                if line.unwrap().is_empty() {
                    break;
                }
            }
            let expired = request.starts_with("GET /expired ");
            let (mime, bytes): (&str, &[u8]) = if expired {
                ("text/html; charset=utf-8", b"<html>expired</html>")
            } else {
                ("image/png", PNG)
            };
            let mut response = format!("HTTP/1.1 200 OK\r\nContent-Type: {mime}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", bytes.len()).into_bytes();
            if request.starts_with("GET ") {
                response.extend_from_slice(bytes);
            }
            stream.write_all(&response).unwrap();
            if expired {
                sent.send(()).unwrap();
                break;
            }
        }
    });

    let dir = tempfile::tempdir().unwrap();
    let mobile = open(dir.path(), Platform::IosStore, "");
    let direct = block(mobile.probe(format!("{base}/media"), None)).unwrap();
    assert_eq!(direct.kind, "direct-image");
    assert_eq!(direct.resolved_url, Some(format!("{base}/media")));
    let download = |path: &str| {
        let url = format!("{base}/{path}");
        let task = mobile.add_web_media(url.clone(), page.clone(), path.into(), "image".into(), "WebMediaTest".into()).unwrap();
        let deadline = Instant::now() + Duration::from_secs(15);
        loop {
            let job = mobile.job(task.id).unwrap();
            assert_eq!(job.url, url);
            assert_eq!(job.page_url.as_deref(), Some(page.as_str()));
            if matches!(job.state, MobileJobState::Done | MobileJobState::Failed) {
                break job;
            }
            assert!(Instant::now() < deadline, "下载超时：{job:?}");
            std::thread::sleep(Duration::from_millis(30));
        }
    };

    let saved = download("media");
    assert_eq!(saved.state, MobileJobState::Done, "{saved:?}");
    let asset = mobile.asset(saved.asset_id.unwrap()).unwrap().unwrap();
    assert_eq!(asset.kind, "image");
    assert_eq!(asset.url, saved.url);
    assert_eq!(asset.page_url, page);
    assert_eq!(asset.path, saved.path.unwrap());
    assert!(asset.path.ends_with(".png"));
    assert_eq!(std::fs::read(&asset.path).unwrap().as_slice(), PNG);

    let expired = download("expired");
    assert_eq!(expired.state, MobileJobState::Failed, "{expired:?}");
    assert!(expired.asset_id.is_none());
    assert_eq!(mobile.library(LibraryQuery::default()).unwrap().total, 1);
    received.recv_timeout(Duration::from_secs(2)).expect("测试服务未收到过期链接的 GET 请求");
}
