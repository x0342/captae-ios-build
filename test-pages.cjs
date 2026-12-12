const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const source = fs.readFileSync(process.argv[2], "utf8");
const script = source.split('let scanScript = #"""')[1].split('"""#')[0];

function scan(page, fixture = {}) {
  const location = new URL(page);
  const document = {
    title: "Example", baseURI: page, images: fixture.images || [],
    getElementById: id => fixture.ids?.[id],
    querySelectorAll: selector => fixture[selector] || [],
  };
  return vm.runInNewContext(script, {
    URL, location, document, navigator: {userAgent: "WebKit"},
    innerHeight: 800, innerWidth: 400,
    performance: {getEntriesByType: () => fixture.resources || []},
  }, {timeout: 1500}).items;
}

const video = "https://media.example.test/play?part=A%2Fb+1";
const images = ["https://media.example.test/a", "https://media.example.test/b"];
const douyin = {loaderData: {video: {videoInfoRes: {item_list: [
  {video: {play_addr: {url_list: [video]}}}
]}}}};
const xhs = {note: {noteDetailMap: {demo: {note: {
  imageList: images.map(urlDefault => ({urlDefault}))
}}}}};
function inline(name, data) {
  return {"script:not([src])": [{textContent: "window." + name + "=" + JSON.stringify(data) + ";"}]};
}

assert.equal(scan("https://www.iesdouyin.com/share/video/100", inline("_ROUTER_DATA", douyin))[0].url, video);
const photos = scan("https://www.xiaohongshu.com/explore/demo", inline("__INITIAL_STATE__", xhs));
assert.deepEqual(Array.from(photos, p => p.url), images);
const tiktok = {__DEFAULT_SCOPE__: {"webapp.video-detail": {itemInfo: {itemStruct: {video: {playAddr: video}}}}}};
assert.equal(scan("https://www.tiktok.com/@example/video/100", {
  ids: {__UNIVERSAL_DATA_FOR_REHYDRATION__: {textContent: JSON.stringify(tiktok)}}
})[0].url, video);
const site = "https://example.test/page";
const structured = scan(site, {'script[type="application/ld+json"]': [
  {textContent: JSON.stringify({"@graph": [{"@type": "AudioObject", contentUrl: "/music.mp3"}]})}
]});
assert.equal(structured[0].kind, "audio");
assert.equal(structured[0].url, "https://example.test/music.mp3");
const player = {
  localName: "video", currentSrc: video, paused: false, ended: false,
  querySelectorAll: () => [], getBoundingClientRect: () => ({width: 350, height: 180, top: 0, left: 0, bottom: 180, right: 350}),
};
const resources = ["blob:x", "https://example.test/seg.ts", "https://example.test/stream.m3u8",
  "https://test:example@example.test/no.mp4"].map(name => ({name}));
const list = scan(site, {"video,audio": [player], resources});
assert.equal(list.length, 2);
assert.equal(list[0].url, video);
assert.equal(list[1].kind, "hls");
assert.equal(scan(site, {"video,audio": [{...player, mediaKeys: {}}], resources}).length, 0);
console.log("Checked webpage media selection with synthetic Douyin, Xiaohongshu, TikTok, JSON-LD, player, HLS and protected content fixtures.");

// The mobile share page can contain just a link to open the native app.
const postID = '9000000000000000001';
const notePath = 'https://www.douyin.com/note/' + postID;
const emptyPage = inline('_ROUTER_DATA', {loaderData:{page:{itemId:postID}}});
assert.equal(scan('https://www.iesdouyin.com/share/note/' + postID + '/', emptyPage).length, 0);
const cards = ['a','b','c','d'].map(key=>({
  currentSrc: 'https://images.example.test/album/' + key + '?query=A%2FB+1',
  naturalWidth: 900, naturalHeight: 1200
}));
const stages = cards.map(card=>({querySelector: key=>key===':scope > div > img'?card:null}));
const root = owner=>({
  querySelector: key=> key.includes('feed-active-video') ? {getAttribute:()=>owner} : {querySelectorAll:()=>stages}
});
const albumPage = owner=>({
  'main[data-e2e="note-detail"]':[root(owner)],
  'video,audio':[player],
  resources: [{name:'https://images.example.test/ads.mp4'}],
  images: [{naturalWidth:512, naturalHeight:512, src:'https://example.test/qrcode.jpg'}]
});
const album = scan(notePath, albumPage(postID));
assert.deepEqual(Array.from(album,x=>x.url), cards.map(c=>c.currentSrc));
assert.equal(scan(notePath, albumPage('9000000000000000002')).length,0);
const oldData = {loaderData:{page:{noteInfoRes:{item_list:[
  {aweme_id:'9000000000000000002',images:[{url_list:['https://example.test/unrelated']}]},
  {aweme_id:postID,images:cards.map(c=>({url_list:['',c.currentSrc]}))}
]}}}};
assert.deepEqual(Array.from(scan(notePath,inline('_ROUTER_DATA',oldData)),x=>x.url),cards.map(c=>c.currentSrc));
console.log("Verified four ordered images, empty mobile page, unrelated media exclusion and exact post ID matching.");
