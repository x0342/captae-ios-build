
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
print("Passed link recognition checks")
