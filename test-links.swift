
let examples = [
  ("复制打开抖音 https://v.douyin.com/Example/ 8pm", "https://v.douyin.com/Example/"),
  ("v.douyin.com/Example/ 03/25 作者", "https://v.douyin.com/Example/"),
  ("笔记 https://xhslink.com/a/Example，看看", "https://xhslink.com/a/Example"),
  ("https://example.com/a%2Fb.mp4?token=A%2B3&x=a+b", "https://example.com/a%2Fb.mp4?token=A%2B3&x=a+b"),
  ("(https://example.com/video(1))", "https://example.com/video(1)")
]
for (text, expected) in examples {
  precondition(SourceLink.first(in: text)?.absoluteString == expected)
}
precondition(SourceLink.first(in: "https://user:password@example.test/") == nil)
precondition(SourceLink.first(in: "没有链接") == nil)
let noteExample = SourceLink.first(in: "复制打开抖音，看看【一篇图文】 https://v.douyin.com/Demo/ 06/17 文案")!
precondition(SourceLink.usesDouyinReader(noteExample))
precondition(SourceLink.douyinPost(noteExample) == nil)
let desktop = "https://www.douyin.com/note/9000001"
for path in ["share/note", "share/slides"] {
  let url = URL(string: "https://www.iesdouyin.com/\(path)/9000001/?example=1")!
  precondition(SourceLink.douyinPost(url)?.absoluteString == desktop)
}
precondition(SourceLink.douyinPost(URL(string: desktop)!)?.absoluteString == desktop)
precondition(!SourceLink.usesDouyinReader(URL(string: "https://douyin.com.example.test/note/9000001")!))
precondition(!SourceLink.usesDouyinReader(URL(string: "https://www.douyin.com/note/abc")!))
print("Passed link recognition checks")
