# Changelog

每个版本必须在此记录变更；发布流程会提取对应版本的段落，作为 GitHub Release
正文并渲染进 Sparkle appcast 的更新说明。段落格式：`## <版本号> - <日期>`，条目必须写成单行。

每个版本先写完整的**英文**部分（`### Added` / `### Fixed` / `### Improved`），再用一条
`---` 分隔，随后是完整的**中文**部分（`### 新增` / `### 修复` / `### 改进`）。英文块与中文块
的条目一一对应、顺序一致。（0.3.19 起采用此双语分块格式；更早的版本沿用旧的中英交替格式。）

## 0.4.2 - 2026-12-12

### Fixed

- **AutoMix**: with smart transitions on, back-to-back tracks from the same album played in order hand over gapless instead of being crossfaded, so albums made to flow from one track into the next play as intended (#263).

---

### 修复

- **AutoMix**：开着智能过渡时，同一张专辑里按顺序相邻的两首歌改为无缝衔接，不再交叉淡入，前后连成一体的专辑能按原样听完（#263）。

## 0.4.1 - 2026-12-11

### Added

- **Downloads**: a separate download quality (by default the playback quality), and songs NetEase won't let you download can come from your enabled audio sources, checked before they are kept (#260, #256).
- **Downloads**: export downloaded songs as “Artist - Title” files — to a folder on macOS, through the share sheet on iOS (#260, #256).

### Fixed

- **Lyrics**: after relaunching, lyrics appear right away instead of after 4–5 seconds (#254).
- **macOS**: switches in Settings use the app's red instead of the system blue, and the Spatial Audio description uses the full row width (#258, #255).
- **macOS**: entering or leaving a playlist no longer flickers (#258, #255).
- **macOS**: card grids no longer break their columns when the sidebar is shown or hidden (#253).
- **iOS**: the comments page opened from the lyrics is no longer empty, and the Personal FM, artist and podcast play buttons respond again (#258, #257, #259).
- **iOS**: lyric lines no longer show twice at line changes, and Daily Recs no longer shows its title twice (#258, #254).
- **iOS**: Import Source in Settings looks like the other rows, and testing a custom source right after importing it no longer reports a failure (#261).

### Improved

- **macOS**: the first opening of Now Playing after launch is smoother, and showing or hiding the sidebar costs less (#252, #253).

---

### 新增

- **下载**：可以单独设置下载音质（默认跟随播放音质）；网易云不让下载的歌会从已启用的音源下载，校验通过后才保存（#260、#256）。
- **下载**：已下载的歌曲可以导出为「歌手 - 歌名」文件，macOS 存到指定文件夹，iOS 通过分享面板（#260、#256）。

### 修复

- **歌词**：重新打开应用后，歌词会马上显示，不用再等 4–5 秒（#254）。
- **macOS**：设置里的开关改用应用的红色，不再是系统蓝；「空间音频」说明会占满整行（#258、#255）。
- **macOS**：进入或返回歌单时不再闪烁（#258、#255）。
- **macOS**：显示或隐藏侧边栏时，卡片网格不再错位（#253）。
- **iOS**：从歌词右滑打开的评论页不再是空的，私人漫游、歌手和播客的播放按钮可以正常点了（#258、#257、#259）。
- **iOS**：换行时歌词不再出现重影，每日推荐的标题不再显示两遍（#258、#254）。
- **iOS**：设置里的「导入音源」和其他行样式一致，导入后马上点「测试」也不会再报失败（#261）。

### 改进

- **macOS**：启动后第一次打开播放页更流畅，显示或隐藏侧边栏的开销更小（#252、#253）。

## 0.4.0 - 2026-12-10

### Added

- **App**: the whole interface is rebuilt in native AppKit on macOS and UIKit on iOS/iPadOS, with Liquid Glass on macOS 26 / iOS 26 and the previous look on earlier systems; scrolling, page transitions and Now Playing are smoother (#248).
- **Podcasts**: a Podcasts page with your subscribed shows plus featured and popular ones, podcast pages with subscribe, play all, oldest/newest order and paged episodes, and a Podcasts tab in search (#133).
- **Custom sources**: import LX Music–style custom source scripts from a file, link or pasted text; they join the built-in sources in one ordered list and are only asked when NetEase refuses a song or offers a trial (#82).
- **Siri and Shortcuts**: play daily recommendations, liked songs, Personal FM, a playlist by name or a song, and pause, resume, skip or like, by voice or from the Shortcuts app (#194).
- **iOS**: AutoMix smart transitions, with gapless and beat-matched crossfades and loudness matching, using the same engine as macOS (#222).
- **macOS**: an opt-in Spatial Audio switch plays through the system player so AirPods Spatial Audio works while AutoMix is off (#179, thanks @Ouyang-Yu).
- **macOS**: the Song Cache switch is back; with it off, played songs are not kept and temporary files are cleaned up (#158).
- **Search**: suggestions while you type, and pasting a NetEase share link or share text opens the playlist, album, artist or song directly (#238, #160).
- **Sharing**: share or copy links for playlists, albums and songs, and kumone:// links open Kumone (#160).
- **Artist**: an All Songs page next to Popular Songs, sorted by popular or latest (#208).
- **Settings**: Show Hot Searches (#101), a lyrics font size slider (#187), and on iOS which tabs to show and whether Search is its own tab (#110).
- **Cloud drive**: songs you uploaded show the lyrics embedded in the file when NetEase has none (#209).
- **Comments**: open sorted by Hot; in Now Playing a single sort button replaces the segment bar.

### Fixed

- **Playback**: songs no longer fail with “Your network environment is at risk” (-460) (#221, #224, #220, #245, thanks @hoshino-rn).
- **iOS**: Now Playing can be pulled down from anywhere, including over the lyrics and the large artwork, and a swipe in from the left edge closes it (#215).
- **macOS**: a stalled audio device no longer freezes the app when playback starts or changes track (#246).

---

### 新增

- **应用**：界面整体用原生 AppKit（macOS）和 UIKit（iOS/iPadOS）重写，macOS 26 / iOS 26 上使用液态玻璃，旧系统保持原来的样式；滚动、页面切换和播放页更流畅（#248）。
- **播客**：新增「播客」页面，包含订阅的播客、精选和热门播客；播客详情页支持订阅、播放全部、正序/倒序和分页加载节目，搜索也新增「播客」分类（#133）。
- **自定义音源**：可以从文件、链接或粘贴文本导入洛雪音乐格式的自定义音源脚本，和内置音源在同一个列表里排序；只在网易云拒绝播放或只给试听时才会使用（#82）。
- **Siri 和快捷指令**：可以用语音或「快捷指令」播放每日推荐、我喜欢的音乐、私人漫游、指定歌单或歌曲，以及暂停、继续、切歌和收藏（#194）。
- **iOS**：支持 AutoMix 智能过渡，和 macOS 使用同一套引擎，提供无缝衔接、卡拍交叉淡化和响度均衡（#222）。
- **macOS**：新增「空间音频」开关（默认关闭），AutoMix 关闭时改用系统播放器，AirPods 空间音频可以生效（#179，感谢 @Ouyang-Yu）。
- **macOS**：恢复「歌曲缓存」开关；关闭后不再保留播放过的歌曲，临时文件会自动清理（#158）。
- **搜索**：输入时显示联想；粘贴网易云分享链接或分享文字会直接打开对应的歌单、专辑、歌手或歌曲（#238、#160）。
- **分享**：歌单、专辑和歌曲可以分享或复制链接，kumone:// 链接可以直接打开 Kumone（#160）。
- **歌手**：「热门单曲」旁新增「全部歌曲」，可按热门或最新排序（#208）。
- **设置**：新增「显示热搜」（#101）、歌词字号调节（#187），iOS 可以设置显示哪些标签、搜索是否单独占一个标签（#110）。
- **云盘**：自己上传的歌如果网易云没有歌词，会显示文件里内嵌的歌词（#209）。
- **评论**：默认按「最热」排序；播放页里改为一个排序按钮，代替原来的切换条。

### 修复

- **播放**：不会再因为「检测到您的网络环境存在风险」(-460) 而无法播放（#221、#224、#220、#245，感谢 @hoshino-rn）。
- **iOS**：播放页可以从任意位置下拉关闭，包括歌词和大封面区域，也可以从左边缘右滑关闭（#215）。
- **macOS**：音频设备卡住时，开始播放或切歌不会再让应用卡死（#246）。

## 0.3.38 - 2026-11-22

### Added

- **macOS**: an Add to Playlist button next to the heart in the player bar saves the playing song to one of your playlists in one click (#232, thanks @WillowBranch127).
- **iOS**: a Swipe Left from Lyrics for Comments switch in Settings turns the swipe off for anyone who triggers it by accident; View Comments stays in the now-playing menu (#225).

### Fixed

- **iOS**: skipping to another song now stops the previous one straight away, instead of letting it play on for a few seconds under the new song's title and lyrics (#221).
- **Now playing**: after a relaunch, the restored song's lyrics load right away instead of spinning until you press play (#219).
- **macOS 26**: with Liquid Glass, the page no longer covers part of the floating sidebar; a gap now runs between them, also with the window inactive (#229).
- **macOS**: opening Roam with a song loaded no longer pushes the sidebar up under the window buttons (#227).
- **macOS**: dragging the desktop lyrics no longer brings a minimized or hidden main window back to the front (#187).
- **Comments**: shared comment pictures no longer have a thin white line along the bottom.

---

### 新增

- **macOS**：播放条爱心旁新增「收藏到歌单」按钮，一键把正在播放的歌收藏到歌单（#232，感谢 @WillowBranch127）。
- **iOS**：设置中新增「左滑歌词查看评论」开关，容易误触的话可以关掉；关掉后播放页菜单中的「查看评论」仍然可用（#225）。

### 修复

- **iOS**：切歌时会立刻停掉上一首，不会再在新歌的歌名和歌词下继续播放上一首几秒（#221）。
- **播放页**：重新打开应用后，恢复的歌曲会直接加载歌词，不用等按下播放才出来（#219）。
- **macOS 26**：开启液态玻璃时，主界面不会再盖住悬浮侧边栏的一部分，两者之间留出间距，窗口失去焦点时也一样（#229）。
- **macOS**：有歌曲时打开「漫游」，侧边栏不会再被顶到窗口按钮下面（#227）。
- **macOS**：拖动桌面歌词时，不会再把已最小化或隐藏的主窗口带回前台（#187）。
- **评论**：分享的评论图片底部不会再有一条细白线。

## 0.3.37 - 2026-11-14

![分享评论 · Share a comment](https://raw.githubusercontent.com/missuo/kumone/v0.3.37/docs/releases/0.3.37-comment-share.png)

![macOS 播放页评论 · Comments on the macOS now-playing page](https://raw.githubusercontent.com/missuo/kumone/v0.3.37/docs/releases/0.3.37-macos-comments.png)

### Added

- **Comments**: long-press a comment (right-click on macOS) to share it as a picture — the comment and who wrote it, with the song's title, artist and cover, over the cover's colours — then share it or save it to Photos (copy it on macOS). Copy Comment copies its text.
- **Comments**: on macOS (and iPad), a Lyrics | Comments switch above the now-playing lyrics shows the playing song's comments in their place; songs without lyrics but with comments now get the column too.

### Fixed

- **iOS 17**: tapping the mini player no longer freezes the app with the now-playing page never appearing; the cause has been found and fixed. Swiping from the lyrics to the comments is back on iOS 16/17 (#213).
- **Now playing**: on iPhone, the volume panel now closes when you tap anywhere else on the page, not only the speaker button again.

---

### 新增

- **评论**：长按一条评论（macOS 上右键）即可把它分享成一张图片：评论内容和评论者，配上歌名、歌手和专辑封面，底色取自封面；可以直接分享或保存到相册（macOS 上为拷贝图片）。「复制评论」可复制评论文字。
- **评论**：macOS（以及 iPad）播放页的歌词上方新增「歌词 | 评论」切换，可在歌词的位置查看正在播放歌曲的评论；没有歌词但有评论的歌曲也会显示这一栏。

### 修复

- **iOS 17**：点击迷你播放条后应用卡死、播放页一直出不来的问题已找到原因并修复；iOS 16/17 上也恢复了歌词左滑查看评论（#213）。
- **播放页**：iPhone 上打开音量面板后，点页面其他任意位置即可关闭，不必再点一次喇叭按钮。

## 0.3.36 - 2026-11-14

### Fixed

- **Third-party sources**: for songs Kuwo won't serve, its 11-second clip suggesting Kuwo Music is no longer played as the song; the next source is tried instead, and copies of the clip already in the cache are removed (#212).
- **iOS 16/17**: opening the now-playing page from the mini player no longer freezes the app on iOS 17. These systems show the lyrics alone; the song's comments stay in its More menu (#213).
- **Comments**: the comments beside the iPhone lyrics no longer keep spinning after a load is interrupted; they load again on their own (#214).
- **iOS**: "Unable to play" now says why — the request that failed, or the code the service answered with when it gave no playback address (#209).

---

### 修复

- **第三方音源**：酷我不给播放的歌，它返回的「建议去酷我音乐收听」的 11 秒提示音不再被当成歌曲播放，会改为尝试下一个音源，已经缓存的这段提示音也会被清掉（#212）。
- **iOS 16/17**：在 iOS 17 上从迷你播放条打开播放页不会再卡死。这两个系统上播放页只显示歌词，评论仍可在歌曲的「更多」菜单中查看（#213）。
- **评论**：iPhone 歌词旁的评论在加载被打断后不会再一直转圈，会自动重新加载（#214）。
- **iOS**：「无法播放」提示现在会写明原因：请求失败的原因，或网易云没给播放地址时返回的代码（#209）。

## 0.3.35 - 2026-11-13

### Added

- **Comments**: on the iPhone now-playing page, swipe left from the lyrics to the song's comments, and right to return; two dots show which page is up. Comments load when you first turn to them and follow the song that is playing.

### Fixed

- **Playback**: a request for a song's playback address that drops, times out or meets a server error is retried once, instead of failing at once with "Unable to play" or switching to a third-party source (#210).
- **iOS**: songs the service can play no longer keep playing from a third-party source copy in the cache; that copy is only used when the service refuses the song. Thanks @yuanruoyu515 (#205, closes #206).
- **iOS 16/17**: the now-playing page no longer stops part way when it opens from the mini player, leaving it short of the top; it now opens as a full-screen page (#213).

---

### 新增

- **评论**：iPhone 播放页的歌词向左滑即可查看这首歌的评论，向右滑回到歌词，底部两个小圆点提示当前页。评论在第一次翻到时才加载，并跟随正在播放的歌曲切换。

### 修复

- **播放**：获取播放地址的请求断线、超时或遇到服务器错误时会自动重试一次，不再直接提示「无法播放」或转到第三方音源（#210）。
- **iOS**：网易云能播放的歌曲，不再一直播放缓存里的第三方音源副本；只有网易云拒绝时才会使用它。感谢 @yuanruoyu515（#205，关闭 #206）。
- **iOS 16/17**：从迷你播放条打开播放页时，不会再停在半路、没有铺满屏幕，现在以全屏页面打开（#213）。

## 0.3.34 - 2026-11-12

### Added

- **Comments**: read a song's comments from its context menu, or on iOS from the now-playing page's More menu — top comments first, then the latest, loading more as you scroll, with the reply each one answers and its likes. Signed in, you can like a comment or take the like back (#113).
- **Search**: on iOS every playlist can be searched (the magnifying glass, or pull down), not only Liked Songs; tapping a result plays the whole playlist from that song (#185).
- **Cloud Disk**: search by song, artist, album or uploaded file name, on macOS and iOS. The cloud disk now loads every song instead of the first 1,000, so search and Play All cover them all (#186).

### Improved

- **iOS**: Daily Recs drops the large cover banner at the top, so the songs start right below the date, title and Play All.

---

### 新增

- **评论**：从歌曲的右键 / 长按菜单，或 iOS 播放页的「更多」菜单查看歌曲评论——先显示热门评论，再显示最新评论，滚动时自动加载更多，并显示所回复的评论和点赞数。登录后可以给评论点赞或取消点赞（#113）。
- **搜索**：iOS 上所有歌单都可以在歌单内搜索（右上角放大镜，或在列表顶部下拉），不再只限「我喜欢的音乐」；点搜索结果会从这首开始播放整个歌单（#185）。
- **音乐云盘**：macOS 和 iOS 都可以按歌名、歌手、专辑或上传的文件名搜索。云盘现在会加载全部歌曲，不再只加载前 1000 首，搜索和「播放全部」都覆盖所有歌曲（#186）。

### 改进

- **iOS**：每日推荐去掉了顶部的大封面横幅，日期、标题和「播放全部」下面直接就是歌曲列表。

## 0.3.33 - 2026-11-12

### Added

- **Login**: sign in with a Cookie when QR or SMS login does not work — paste a browser Cookie with `MUSIC_U` (and optionally `__csrf`); it is verified on its own before it replaces the current session. Thanks @mvanhorn (#176, closes #150).
- **Recommendations**: add a song or an artist to the account's music blacklist from a song's menu, the now-playing page's More menu or an artist page, on macOS and iOS. The daily recommendations' "Not interested" is now on iOS too. Thanks @yamakze (#195).

### Fixed

- **Recently Played**: lists the songs you played last, newest first, with when each was played, as the official app does; it used to show the listening ranking by play count, which stays available under Top This Week and Top All Time (#198).
- **Storage**: the device's used space counts purgeable space as available, matching the system's storage settings (#199).

### Improved

- **macOS**: on Sequoia the sidebar's first item sits where the system sidebar put it, and Back returns to the front of the page title, following the page's edge, with hover and press feedback. Thanks @yamakze (#196).
- **macOS**: built with the macOS 27.2 SDK, so on macOS 27 the window takes on the system's current look, such as the new traffic-light buttons (#197).

---

### 新增

- **登录**：扫码或短信登录用不了时，可以用 Cookie 登录——粘贴浏览器里包含 `MUSIC_U`（可选 `__csrf`）的 Cookie，验证通过后才会替换当前会话。感谢 @mvanhorn（#176，关闭 #150）。
- **推荐**：在 macOS 和 iOS 上，可以从歌曲菜单、播放页「更多」菜单或歌手页，把单曲或音乐人加入账号的音乐黑名单。每日推荐的「不感兴趣」也来到了 iOS。感谢 @yamakze（#195）。

### 修复

- **最近播放**：按播放时间从新到旧列出最近听过的歌，并显示播放时间，与官方 App 一致；此前显示的是按播放次数排序的听歌排行，现在保留在「本周排行」和「总排行」中（#198）。
- **存储空间**：设备已用空间把可清除空间算作可用，与系统的存储设置一致（#199）。

### 改进

- **macOS**：Sequoia 上侧栏首项的位置与系统侧栏一致；返回按钮回到页面标题前，跟随页面边缘，并有悬浮和按下反馈。感谢 @yamakze（#196）。
- **macOS**：改用 macOS 27.2 SDK 构建，在 macOS 27 上窗口会使用系统当前的外观，例如新的红绿灯按钮（#197）。

## 0.3.32 - 2026-11-09

### Added

- **iOS**: eight sound-effect presets and a ten-band custom equalizer on the now-playing page and in Settings, with a live response curve. A change applies to the playing track without rebuilding the player (#191).

### Improved

- **iOS**: the app follows the system language, English or Simplified Chinese, as the macOS app does (#191).
- **Localization**: the English interface is complete on macOS, iOS and CarPlay. Album, playlist, artist and search pages, the iOS updater and CarPlay no longer fall back to Chinese, and VoiceOver reads the now-playing buttons in English. CarPlay play counts use K/M/B in English.
- **Downloads**: a failed download now says why — the service's own reason (such as a risk-control refusal) or the system error code — instead of only asking you to check the network (#141).

---

### 新增

- **iOS**：播放页和设置里新增八种音效预设和十段自定义均衡器，并带实时频率响应曲线。切换后直接作用于当前播放，不用重建播放器（#191）。

### 改进

- **iOS**：与 macOS 一样跟随系统语言，支持英文和简体中文（#191）。
- **本地化**：macOS、iOS 与 CarPlay 的英文界面补齐。专辑、歌单、歌手与搜索页面、iOS 更新流程和 CarPlay 不再夹杂中文，播放页按钮的 VoiceOver 朗读也有了英文。CarPlay 的播放次数在英文下使用 K/M/B。
- **下载**：下载失败时会说明原因（如服务端的风控拒绝）或系统错误码，而不再只提示检查网络（#141）。

## 0.3.31 - 2026-11-09

### Fixed

- **Downloads**: lossless and Hi-Res downloads no longer fail with "Audio verification failed": the CDN labels FLAC files as MP3, and that label no longer rejects a file whose checksum and decoding are already verified (#147).

---

### 修复

- **下载**：无损和 Hi-Res 音质下载不再报「音频校验失败」。CDN 会把 FLAC 文件标成 MP3 类型，现在不再因为这个标签拒收已通过校验和解码验证的文件（#147）。

## 0.3.30 - 2026-11-09

### Fixed

- **macOS**: on macOS 15 Sequoia, the toolbar search field stays at the trailing end of the window instead of sitting beside the sidebar toggle and covering the page title (#188).
- **macOS**: on macOS 15 Sequoia, the sidebar is back to the system sidebar material, flush with the window edge, and the toolbar is back to its standard height (#193).

---

### 修复

- **macOS**：在 macOS 15 Sequoia 上，工具栏搜索框保持在窗口右侧，而不再挤在侧栏按钮旁边挡住页面标题（#188）。
- **macOS**：在 macOS 15 Sequoia 上，侧栏恢复系统原生侧栏材质并贴齐窗口边缘，工具栏恢复标准高度（#193）。

## 0.3.29 - 2026-11-06

### Fixed

- **macOS**: the now-playing page opens and closes cleanly — the page title, search field and sidebar toggle no longer hang over it while it moves, it no longer snaps into place at the end, and the thin white line beside the window buttons is gone; its collapse button is larger, sits in the top-right corner and always answers clicks.
- **iOS**: adding a song to a playlist from the now-playing page shows the confirmation over the page; a song that is already in the playlist says so, and any other failure is shown inside the playlist picker (#182).
- **iOS**: the search field stays visible when the Search tab opens.

### Improved

- **macOS**: hiding and showing the sidebar is smooth — the sidebar stays put and the page slides over it, the toggle never leaves its place beside the window buttons, the page title moves with the page, and View → Hide/Show Sidebar (⌃⌘S) is back.
- **macOS**: the back button follows the sidebar toggle and, like it, is drawn without a glass capsule.
- **macOS**: in the player bar, the like button sits right after the song title.

---

### 修复

- **macOS**：播放页的打开和收起更干净——移动过程中页面标题、搜索框和侧栏按钮不再浮在播放页上，结束时不再突然跳一下，红绿灯旁的白色细线也没有了；收起按钮更大，移到右上角，并且每次点击都能响应。
- **iOS**：在播放页把歌曲收藏到歌单时，提示直接显示在播放页上；歌单里已有这首歌时会明确提示，其他失败会显示在歌单选择框里（#182）。
- **iOS**：打开搜索页时搜索框保持可见。

### 改进

- **macOS**：收起和展开侧栏不再卡顿——侧栏固定不动，由右侧页面滑动覆盖；切换按钮始终在红绿灯旁边不动，页面标题跟随页面移动，「显示」菜单中的「隐藏/显示边栏」（⌃⌘S）也恢复了。
- **macOS**：返回按钮跟在侧栏按钮之后，并和它一样去掉了玻璃胶囊。
- **macOS**：播放条里的「喜欢」按钮紧跟在歌名后面。

## 0.3.28 - 2026-11-04

### Improved

- **macOS**: the bundle identifier is now `sb.moe.kumone`. After updating, settings and caches start fresh, the first-launch check appears once more, the iCloud sync passphrase has to be entered again and system permissions (such as notifications) need granting again; sign-in and offline downloads carry over.
- **iOS**: the bundle identifier is now `sb.moe.kumone-ios`. AltStore and other sideloading tools install it as a separate app; once it is set up, the old one can be deleted.

---

### 改进

- **macOS**：bundle ID 改为 `sb.moe.kumone`。更新后设置和缓存会重置，需要再做一次首次启动验证、重新输入 iCloud 同步口令，并重新授予通知等系统权限；登录状态和离线下载保留。
- **iOS**：bundle ID 改为 `sb.moe.kumone-ios`。AltStore 等侧载工具会把它装成一个新的 App，设置好之后可以删除旧版。

## 0.3.27 - 2026-11-04

### Added

- **iOS + macOS**: a short first-launch check — answer two simple arithmetic questions to get started.

### Improved

- **iOS + macOS**: sign-in, recommendation and library screens no longer name a specific service — the QR sign-in now just says to scan with the official app.
- **iOS**: the bundle identifier is `sb.moe.kumone` again.

---

### 新增

- **iOS + macOS**：首次启动新增一个小验证——答对两道简单的算术题即可开始使用。

### 改进

- **iOS + macOS**：登录、推荐和资料库页面不再出现具体服务的名称，扫码登录改为提示用官方 App 扫码。
- **iOS**：bundle ID 恢复为 `sb.moe.kumone`。

## 0.3.26 - 2026-11-03

### Added

- **macOS**: desktop lyrics now sing along — with 逐字歌词（卡拉OK） on, the floating line lights up character by character from the song's word timings, the same wipe as the now-playing page; it freezes while paused and keeps running with the main window hidden (#174).

### Improved

- **macOS**: the About window credits MOE AI LLC.

---

### 新增

- **macOS**：桌面歌词支持逐字卡拉 OK——开启「逐字歌词（卡拉OK）」后，悬浮歌词按歌曲的逐字时间逐个亮起，与播放页同一套扫光；暂停时停住，主窗口隐藏时照常运行（#174）。

### 改进

- **macOS**：关于窗口的版权署名改为 MOE AI LLC。

## 0.3.25 - 2026-11-03

### Added

- **iOS + macOS**: a new app icon — a geometric K monogram in white on the app's vermilion accent, drawn as an Icon Composer bundle so macOS 26 renders it with the system's glass treatment (#173).
- **macOS**: a native menu bar player — cover, title, artist, elapsed time and a like button, with play/pause, previous, next and Settings in its overflow menu. Off by default; turn it on under Settings → 通用 → 在菜单栏显示. Thanks @yamakze (#155, closes #132).
- **iOS**: a landscape "immersive lyrics" (karaoke) player style — centred word-by-word lyrics on a slowly drifting blurred-cover backdrop, with the track info bottom-left and the transport bottom-right; pick it under Settings → 外观 → 横屏播放页样式 (defaults to the classic two-column layout). Thanks @yxxbc (#167).
- **iOS**: iPhone Duo support — track rows and the album/artist pages follow the inner display's regular size classes, and shelves stop at the trailing status-bar column instead of drawing into it (#170).
- **iOS**: a TestFlight build configuration (`make testflight`); TestFlight and App Store builds skip the launch-time update check and the TrollStore / IPA update controls in Settings (#172).

### Fixed

- **iOS + macOS**: editing a search query and searching the previous text again no longer shows an empty "没有找到相关结果" — responses for an older query are dropped, loading is tracked per tab, and a failed request is retried on the next submit instead of being cached as empty (#162, fixes #159).
- **macOS**: the search field inside a playlist (e.g. 我喜欢的音乐) no longer loses focus after every typed or deleted character — filtering now refreshes the song rows instead of reloading the whole table. Based on the analysis by @menglongyanyu (#156, fixes #142).
- **iOS**: tapping the Dynamic Island / system Now Playing brings the app to the foreground more reliably — playback now runs under an `MPNowPlayingSession` bound to the player, re-claimed on resume; installs that cannot activate a session fall back to the shared Now Playing centers so lock-screen and Control Center controls still appear. Thanks @yxxbc (#167, #171; #40, #124).
- **iOS**: the bottom transport buttons no longer shift sideways for a moment when the track changes, and old and new lyrics no longer cross-fade on top of each other (#167, #171).
- **macOS**: the CoreAudio overload callback is now delivered asynchronously, removing a rare deadlock while the audio engine is torn down or restarted. Thanks @yamakze (#153).

### Improved

- **macOS**: the app is about 57% smaller (bundle 205 → 88 MB) — the ~107 MB Metal kernels for stem separation ship compressed and are unpacked on first use, and release builds strip local symbols with the dSYM kept for crash symbolication. Thanks @yamakze (#153).
- **macOS**: progressive playback no longer keeps the not-yet-decoded part of a download in memory — it is read back from the on-disk cache mirror in 32 KiB chunks, so peak memory stays flat regardless of file size. Thanks @yamakze (#164, #161).
- **macOS**: switching tracks quickly cancels the previous track's source resolution, lyrics, prefetch download and analysis instead of letting them finish in the background; a shared download is only cancelled once its last consumer leaves. Thanks @yamakze (#165, #161).
- **macOS**: with AutoMix off, the next track is no longer prefetched and analysed during plain playback; turning AutoMix on resumes the preparation. Thanks @yamakze (#166, #161).
- **iOS**: tighter browsing pages — less space between sections and between a section title and its cards, single-line shelf titles, and no blank band under each shelf (#170).

---

### 新增

- **iOS + macOS**：全新 App 图标——朱红底色上的白色几何 K 字母，以 Icon Composer 包提供，macOS 26 会用系统玻璃效果渲染（#173）。
- **macOS**：原生菜单栏播放器——封面、歌名、歌手、播放时间和喜欢按钮，播放/暂停、上一首、下一首与设置入口收纳在更多菜单中。默认关闭，在 设置 → 通用 → 在菜单栏显示 开启。感谢 @yamakze（#155，关闭 #132）。
- **iOS**：横屏「沉浸歌词（卡拉 OK）」播放页样式——逐字扫光的歌词居中显示，背景是缓慢漂移的模糊封面，左下角曲目信息、右下角播放控制；在 设置 → 外观 → 横屏播放页样式 中选择（默认仍为经典双栏）。感谢 @yxxbc（#167）。
- **iOS**：适配 iPhone Duo——歌曲行和专辑、歌手页面按内屏的 regular 尺寸类布局，推荐栏在右侧状态栏列处截止，不再画进去（#170）。
- **iOS**：新增 TestFlight 构建配置（`make testflight`）；TestFlight 与 App Store 版本不再在启动时检查更新，设置里也不再显示 TrollStore / IPA 更新入口（#172）。

### 修复

- **iOS + macOS**：修改搜索词后再搜回之前的文本不再显示空的「没有找到相关结果」——旧搜索词的响应会被丢弃，加载状态按标签页分别记录，失败的请求下次提交时会重试而不是被当作空结果缓存（#162，修复 #159）。
- **macOS**：歌单内（如 我喜欢的音乐）的搜索框不再每输入或删除一个字符就失去焦点——过滤时只刷新歌曲行而不再整表重载。基于 @menglongyanyu 的分析（#156，修复 #142）。
- **iOS**：点击灵动岛 / 系统正在播放更可靠地把 App 拉回前台——播放现在挂在绑定到播放器的 `MPNowPlayingSession` 下，恢复播放时会重新声明；无法激活会话的安装会回退到共享的正在播放中心，锁屏和控制中心的控制按钮仍会出现。感谢 @yxxbc（#167、#171；#40、#124）。
- **iOS**：换歌瞬间底部控制按钮不再横向跳动，新旧歌词也不再交叉淡入淡出叠在一起（#167、#171）。
- **macOS**：CoreAudio 过载回调改为异步投递，消除音频引擎销毁或重启时偶发的死锁。感谢 @yamakze（#153）。

### 改进

- **macOS**：App 体积缩小约 57%（包体 205 → 88 MB）——人声分离用的约 107 MB Metal 内核改为压缩内置、首次使用时解压，Release 构建剥离本地符号并单独保留 dSYM 以便崩溃符号化。感谢 @yamakze（#153）。
- **macOS**：边下边播不再把尚未解码的下载内容留在内存里——改为从磁盘缓存镜像按 32 KiB 分块读回，峰值内存不再随文件大小增长。感谢 @yamakze（#164、#161）。
- **macOS**：快速切歌会取消上一首的音源解析、歌词、预取下载和分析，不再让它们在后台跑完；共享的下载只在最后一个使用者退出时才取消。感谢 @yamakze（#165、#161）。
- **macOS**：关闭 AutoMix 时，普通播放不再预取和分析下一首；开启后恢复准备流程。感谢 @yamakze（#166、#161）。
- **iOS**：浏览页面更紧凑——板块之间、板块标题与卡片之间的间距缩小，推荐栏标题单行显示，每个推荐栏下方不再留空白带（#170）。

## 0.3.24 - 2026-10-28

### Fixed

- **iOS**: the mini player briefly lost its layout after leaving the Now Playing screen — the accessory placement reads nil for a few seconds while the zoom transition returns it to the tab bar, and the last reported placement is now kept through that interval.

### Improved

- **iOS + macOS**: every request is now routed through the eapi as the desktop client; phone-number login and following an artist answer -460 (检测到您的网络环境存在风险) through the eapi, so those calls and the SMS code go through the plain web API, and the QR login uses type 3 with the /nuser/account/get account lookup, as the desktop client does.

---

### 修复

- **iOS**：从正在播放页面返回后，迷你播放器会短暂丢失布局——缩放过渡回到标签栏的几秒内 accessory 位置读取为 nil，现在这段时间内保留上一次上报的位置。

### 改进

- **iOS + macOS**：所有请求改走 eapi 并以桌面客户端身份发送；手机号登录和关注歌手在 eapi 下返回 -460（检测到您的网络环境存在风险），这几个调用和短信验证码改走普通 Web API，扫码登录改用 type 3 并通过 /nuser/account/get 查询账号，与桌面客户端一致。

## 0.3.23 - 2026-10-27

### Fixed

- **iOS + macOS**: liking a song no longer fails with "当前环境异常，已取消喜欢" — the like, removing a song from Personal FM and song details now go through the desktop-client API as a device that stays the same across launches it (#81).

### Improved

- **iOS + macOS**: every desktop-client request — playback URLs, downloads, search, charts — now identifies this install with a device ID made once and kept, instead of a constant every install shared, which the risk control had started to refuse.

---

### 修复

- **iOS + macOS**：点击喜欢不再提示「当前环境异常，已取消喜欢」——喜欢、私人漫游中移除歌曲和歌曲详情改走桌面客户端接口，并以每次启动都相同的设备 ID 发送请求（#81）。

### 改进

- **iOS + macOS**：所有桌面客户端接口（播放地址、下载、搜索、排行榜）改用安装时生成并持久保存的设备 ID，不再所有用户共用同一个标识——风控已开始拒绝这种请求。

## 0.3.22 - 2026-10-27

### Added

- **iOS + macOS**: a setting to stop the now-playing artwork from opening the album when clicked — Settings → 点击封面打开专辑, on by default. Thanks @danielzmeow (#144, closes #143).
- **iOS + macOS**: word-by-word lyrics now run for every song — when there is no verbatim timing for a track, the line's time is spread across its characters, so the karaoke wipe no longer falls back to plain line highlighting. Punctuation and spaces light up with the character before them instead of taking singing time of their own.

### Fixed

- **macOS**: the collapse chevron on the immersive now-playing page is clickable again — the hidden toolbar's sidebar-toggle slot was swallowing the click, so the page only answered to Escape.
- **iOS + macOS**: translations and romaji line up with verbatim lyrics that start a few hundred milliseconds off the plain lyric grid (those lines used to show no translation), and a song that ships verbatim lyrics without a plain body shows its lyrics instead of none.
- **iOS + macOS**: the English settings page no longer shows untranslated labels for the now-playing mode, ambient colour, desktop lyrics and update options. Thanks @danielzmeow (#145).

---

### 新增

- **iOS + macOS**：新增「点击封面打开专辑」开关（设置 → 播放页），默认开启；关闭后播放页点击封面不再跳转到专辑。感谢 @danielzmeow（#144，关闭 #143）。
- **iOS + macOS**：逐字歌词覆盖所有歌曲——没有逐字时间轴的歌曲，把每行时长按字分摊，卡拉OK 式逐字点亮不再退回整行高亮；标点和空格不再占用演唱时间，跟随前一个字点亮。

### 修复

- **macOS**：沉浸式播放页左上角的收起按钮恢复可点击——此前被隐藏工具栏中侧边栏开关的占位区域挡住，只能按 Esc 关闭。
- **iOS + macOS**：逐字歌词与普通歌词时间轴相差几百毫秒时，翻译和罗马音不再丢失；只有逐字歌词、没有普通歌词的歌曲也能正常显示歌词。
- **iOS + macOS**：英文界面的设置页补齐了播放页模式、环境色、桌面歌词、更新等选项的翻译。感谢 @danielzmeow（#145）。

## 0.3.21 - 2026-10-19

### Added

- **iOS + macOS**: offline downloads — download songs and whole playlists for offline listening, with a 「已下载」 library and a storage page to see usage and manage space. Thanks @xyspg (#111).
- **macOS**: customizable keyboard shortcuts for playback actions, plus optional system-wide (global) hotkeys — set them under Settings → 快捷键. Global hotkeys are off by default. Thanks @WillowBranch127 (#125, closes #122).
- **iOS + macOS**: iCloud sync (off by default) — continue playback where another device left off, keep settings in sync, and optionally share your sign-in between devices through iCloud Drive or a folder you choose. Shared sign-ins are encrypted with a sync password you set, and signing out revokes the session once no other device is using it. Thanks @yamakze (#138).

### Fixed

- **iOS + macOS**: Audio now retries on the twin CDN host when one host is unreachable — fixing playback that occasionally stalled mid-queue (progress kept running) or wouldn't replay a just-played song on a poor network. Thanks @xyspg (#115, closes #106).
- **macOS**: AutoMix no longer jumps the playhead backward (misaligning the progress bar and lyrics) when you pause and then resume. Thanks @WillowBranch127 (#126).
- **macOS**: AutoMix no longer drops out briefly when you resume after a pause. Thanks @XerWandeRer (#140, closes #136).
- **macOS**: scrolling the lyrics with a trackpad or mouse wheel no longer snaps back to the current line, and lines stay unblurred while you scroll. Thanks @xyspg (#139).
- **macOS**: the window buttons stay in place on the immersive now-playing page. Thanks @yxxbc (#130, closes #128).
- **macOS**: the Settings sub-pages (存储空间, 快捷键) have a back button that no longer overlaps the window controls, and Settings reopens on its main page. Thanks @yamakze (#135).

### Improved

- **iOS + macOS**: the now-playing page uses far less CPU — on macOS about 5% of a core while playing instead of about 50% — and frees its memory while the window is minimised. Thanks @yxxbc (#129, closes #131).
- **macOS**: large playlists such as Liked Songs (1,000+ songs) scroll and load much more smoothly, artwork is decoded at the size it is shown, and the sidebar animates with less work. After updating, each cached song is downloaded once more on its next play. Thanks @morefreefg (#127).
- **macOS**: Settings is tidier — AutoMix shows its options only when it is on, keyboard shortcuts switch between in-app and global with a segmented control, and clearing the song cache now runs right away without a confirmation. Thanks @yamakze (#135).
- **macOS**: on macOS 26 and later the app now uses the current system window style. Thanks @yxxbc (#130).

---

### 新增

- **iOS + macOS**：离线下载——可下载单曲和整个歌单离线收听,新增「已下载」库和存储用量 / 管理页。感谢 @xyspg（#111）。
- **macOS**：可自定义播放等操作的键盘快捷键,并支持可选的全局(系统级)快捷键——在 设置 → 快捷键 里设置,全局快捷键默认关闭。感谢 @WillowBranch127（#125，关闭 #122）。
- **iOS + macOS**：iCloud 同步(默认关闭)——在另一台设备上接续播放、同步设置,并可通过 iCloud 云盘或自选文件夹在设备间共享登录。共享的登录信息以你设置的同步密码加密,退出登录时若已没有其他设备在用该会话,会一并注销。感谢 @yamakze（#138）。

### 修复

- **iOS + macOS**：音频在某个 CDN 主机不可达时会自动重试其孪生主机——修复了弱网下偶发的「队列中途卡住(进度还在走)」和「刚听过的歌无法重播」。感谢 @xyspg（#115，关闭 #106）。
- **macOS**：AutoMix 暂停后恢复播放时,播放头不再往回跳(导致进度条和歌词错位)。感谢 @WillowBranch127（#126）。
- **macOS**：AutoMix 暂停后恢复播放时不再短暂断音。感谢 @XerWandeRer（#140，关闭 #136）。
- **macOS**：用触控板或鼠标滚轮翻看歌词时不再被拉回当前句,滚动期间歌词也不再模糊。感谢 @xyspg（#139）。
- **macOS**：沉浸式播放页上的窗口按钮不再错位。感谢 @yxxbc（#130，关闭 #128）。
- **macOS**：设置的二级页面(存储空间、快捷键)返回按钮不再与窗口控件重叠,重新打开设置时回到首页。感谢 @yamakze（#135）。

### 改进

- **iOS + macOS**：播放页的 CPU 占用大幅降低——macOS 上播放时约占 5% 个核心,此前约 50%——窗口最小化时还会释放内存。感谢 @yxxbc（#129，关闭 #131）。
- **macOS**：「我喜欢的音乐」等大歌单(1000 首以上)加载和滚动更流畅,封面按显示尺寸解码,侧边栏动画开销更小。更新后,已缓存的歌曲下次播放时会重新下载一次。感谢 @morefreefg（#127）。
- **macOS**：设置更简洁——AutoMix 仅在开启后显示子选项,快捷键用分段控件切换应用内 / 全局,清除歌曲缓存改为直接执行,不再弹出确认。感谢 @yamakze（#135）。
- **macOS**：在 macOS 26 及以上版本,应用改用当前的系统窗口样式。感谢 @yxxbc（#130）。

## 0.3.20 - 2026-10-03

### Added

- **macOS** (experimental): AutoMix — an Apple-Music-style continuous-playback mode with beat-matched transitions, optional stem separation, loudness compensation and an output-device picker, on a new dual-deck AVAudioEngine backend. Off by default; turn it on in Settings. Thanks @XerWandeRer (#102).
- **iOS**: search and sort within the Liked Songs playlist. Thanks @yamakze (#121).
- **Release**: every release now also ships an AltStore / SideStore source (`altstore.json`) for one-tap sideload updates. Thanks @vancez (#112).

### Fixed

- **iOS + macOS**: home-page loading placeholders and the 新碟上架 album cards stay within the content width instead of overflowing it. Thanks @sld272 (#119).

---

### 新增

- **macOS**（实验性）：AutoMix——类 Apple Music 的连续播放模式,支持节拍对齐的过渡、可选的人声 / 伴奏分离、响度补偿与输出设备选择,基于全新的双 deck AVAudioEngine 后端。默认关闭,可在设置里开启。感谢 @XerWandeRer（#102）。
- **iOS**：「我喜欢的音乐」歌单内支持搜索与排序。感谢 @yamakze（#121）。
- **发布**：每次发布额外提供 AltStore / SideStore 源（`altstore.json`),可在 AltStore 里一键更新侧载。感谢 @vancez（#112）。

### 修复

- **iOS + macOS**：首页加载占位与「新碟上架」专辑卡片不再超出内容宽度。感谢 @sld272（#119）。

## 0.3.19 - 2026-09-23

### Added

- **iOS + macOS**: an optional on-disk song cache (on by default, 100–1000 MB) — recently played tracks play from local storage, so replays work offline and rapid track switching is smoother; adjust the size or clear it in Settings. Thanks @yamakze (#109, part of #106).
- **iOS + macOS**: per-source control for grey (unavailable) tracks — enable or disable each fallback audio source (酷狗 / 酷我 / …) in Settings, plus stricter title/artist/duration match validation so a wrong song is no longer substituted. Thanks @yamakze (#104, addresses #77).

### Fixed

- **macOS**: the Settings 「播放页模式」 picker now offers only the two layouts macOS actually renders (黑胶 / 经典) instead of four. (#105)
- **macOS**: the now-playing page slides in more smoothly — the titlebar and ambient tint fade out as the page rises, the arrow cursor no longer leaks from the sidebar divider onto the page, and the artwork cross-fades in. Thanks @sld272 (#100).
- **iOS**: tapping a track's cover in a list now plays it directly instead of opening the album, and the now-playing volume control moved into a compact popover. Thanks @yamakze (#108, part of #106).

---

### 新增

- **iOS + macOS**：可选的本地歌曲缓存(默认开启,100–1000 MB)——最近听过的歌从本地播放,断网也能重播、快速切歌更顺;可在设置里调整大小或清除。感谢 @yamakze（#109，#106 的一部分）。
- **iOS + macOS**：灰色(无版权)歌曲的音源可逐个开关——在设置里启用 / 禁用每个备用音源(酷狗 / 酷我 / …),并加入更严格的标题 / 歌手 / 时长匹配校验,不再匹配到错误的歌曲。感谢 @yamakze（#104，缓解 #77）。

### 修复

- **macOS**：设置里的「播放页模式」现在只提供 macOS 实际支持的两种(黑胶 / 经典),不再显示四种。（#105）
- **macOS**：进入播放页的动画更顺滑——标题栏与环境色随页面升起淡出,侧栏分隔条的箭头光标不再渗到播放页上,封面淡入。感谢 @sld272（#100）。
- **iOS**：列表里点击歌曲封面现在直接播放,而不是进入专辑,播放页音量改为紧凑的弹出条。感谢 @yamakze（#108，#106 的一部分）。

## 0.3.18 - 2026-09-16

### Added / 新增

- **iOS + macOS**: a sleep timer — stop playback after a set duration or at the end of the current track, from the 播放 menu (macOS) or the now-playing more-actions menu (iOS). Thanks @yamakze (#98, closes #96).
- **iOS + macOS**：新增睡眠定时——可在设定时长后、或当前歌曲播完后停止播放,入口在「播放」菜单(macOS)或播放页的更多菜单(iOS)。感谢 @yamakze（#98，关闭 #96）。
- **iOS + macOS**: jump from a playing track to its artist or album page (and play from there) via the artwork / track menu. Thanks @yamakze (#95, closes #80).
- **iOS + macOS**：可从正在播放的歌曲跳转到其歌手或专辑页并从那里播放(通过封面 / 歌曲菜单)。感谢 @yamakze（#95，关闭 #80）。
- **macOS**: an ambient background behind the main window derived from the current track's artwork — a soft color wash plus a subtle titlebar tint that follows the playing song. On by default; toggle it off or adjust the intensity in Settings. Thanks @yamakze (#86).
- **macOS**：主窗口新增取自当前封面的氛围背景——柔和的色彩铺底 + 淡淡的标题栏染色，随播放歌曲变化。默认开启,可在设置里关闭或调节强度。感谢 @yamakze（#86）。
- **iOS**: the artwork ambient background is now available on iOS too, with the same toggle + intensity slider in Settings. Thanks @yamakze (#99).
- **iOS**：封面氛围背景现在 iOS 也支持,设置里同样有开关与强度滑块。感谢 @yamakze（#99）。

### Fixed / 修复

- **macOS**: the now-playing artwork no longer snaps out of place during the open/close transition when the image finishes loading mid-animation. Thanks @Perfect9s (#92).
- **macOS**：进入 / 退出播放页时,封面即使在动画途中才加载完也不再错位跳动。感谢 @Perfect9s（#92）。
- **macOS**: the main-window titlebar ambient tint now matches the app's light/dark appearance instead of lagging a step behind it. Thanks @yamakze (#93).
- **macOS**：主窗口标题栏的氛围染色现在会正确匹配 App 的浅色 / 深色外观,不再慢一拍。感谢 @yamakze（#93）。
- **macOS**: switching a fixed theme (Light/Dark) back to "follow system" now updates the native titlebars of both the main and Settings windows immediately, via `NSApp.appearance`. (#94)
- **macOS**：把固定主题(浅色 / 深色)切回「跟随系统」时,主窗口与设置窗口的原生标题栏现在会通过 `NSApp.appearance` 立即同步。（#94）

- **macOS**: the toolbar search field and the floating player bar now keep more clearance from the window's rounded corners, so their capsules no longer nearly touch the window edges and the inner/outer corner radii stop visually merging. (#88)
- **macOS**：工具栏搜索框与悬浮播放条现在与窗口圆角保持更多间距,不再几乎贴住窗口边缘,内外圆角也不再互相干扰。（#88）
- **macOS**: the album artwork in the player bar and the immersive now-playing page no longer shows a stray blue focus ring (macOS 27 drew the system focus ring on those decorative artwork buttons). (#97)
- **macOS**：播放条与沉浸播放页的专辑封面不再出现多余的蓝色聚焦边框（macOS 27 会在这些装饰性封面按钮上绘制系统聚焦环）。（#97）

## 0.3.17 - 2026-09-10

### Added / 新增

- **macOS**: a 「减少推荐」 (reduce recommendation) right-click action on un-liked songs in 每日推荐 and 私人雷达 lists — it asks the server to swap the song out and replaces it in place. Thanks @yamakze (#84, closes #74).
- **macOS**：每日推荐 / 私人雷达 列表里,未收藏歌曲的右键菜单新增「减少推荐」——会请求服务端替换该歌曲并就地替换。感谢 @yamakze（#84，关闭 #74）。

### Fixed / 修复

- **iOS**: the lock screen and Dynamic Island Now Playing controls show previous/next track again instead of back-15s/forward-15s. Registering the ±15s skip commands (added for CarPlay in 0.3.15) made iOS pick the podcast-style skip layout system-wide and hid the track buttons; those commands are removed, so previous/next are the media buttons everywhere (CarPlay included). (#83, #87)
- **iOS**：锁屏与灵动岛的「正在播放」控制重新显示上一首 / 下一首，而不是后退 15 秒 / 前进 15 秒。此前为 CarPlay 注册的 ±15 秒快进快退命令（0.3.15 引入）让 iOS 在全局采用了播客式布局、把切歌按钮挤掉了；现已移除这两个命令，上一首 / 下一首恢复为各处（含 CarPlay）的系统媒体按钮。（#83、#87）
- **macOS**: the search results page no longer shows a second, empty system search box on top of the toolbar search field — the page's `.searchable` bar is now iOS-only. Thanks @yamakze (#90, closes #89).
- **macOS**：搜索结果页不再在工具栏搜索框之外多出一个空的系统搜索框——结果页的 `.searchable` 搜索栏改为仅 iOS 使用。感谢 @yamakze（#90，关闭 #89）。

## 0.3.16 - 2026-09-03

### Added / 新增

- **iOS**: CarPlay Now Playing gains a working Up Next button — tapping it pushes the live playback queue (current track pinned on top, up to 300 upcoming rows), and picking a row jumps straight to that track. Outside FM mode the button row also gains 随机 and 循环 controls whose icons track `shuffleEnabled` / `repeatMode`, and the album-artist button opens the current track's album (falling back to its first artist for cloud-disk tracks with no album). Thanks @MikeChongCan (#54).
- **iOS**：CarPlay Now Playing 的「播放队列」按钮现在可用——点击弹出实时播放队列（当前曲目置顶，最多 300 条待播），点任意一行直接跳转播放。非 FM 模式下按钮区新增 随机 / 循环 控件，图标跟随 `shuffleEnabled` 与 `repeatMode` 变化；专辑歌手按钮可跳转当前曲目的专辑（云盘歌曲等无专辑信息时回退到第一位歌手）。感谢 @MikeChongCan（#54）。
- **Build**: `make configure` / `make configure-carplay` select which capabilities the iOS build ships with, plus `make build` / `test` / `app` / `project` wrappers. Run `make` for the list. (#54)
- **Build**：新增 `make configure` / `make configure-carplay` 切换 iOS 构建包含的能力，另有 `make build` / `test` / `app` / `project` 等封装。执行 `make` 查看全部目标。（#54）

### Changed / 变更

- **iOS**: CarPlay is now excluded from the default build entirely, not just left unsigned — `UISupportsCarPlay` and the `CPTemplateApplicationSceneSessionRoleApplication` scene declaration have moved out of `ios/Config/Info.plist` and are injected, together with the `com.apple.developer.carplay-audio` entitlement, only by `make configure-carplay`. The overlay is written to untracked files and never touches the Xcode project, so enabling CarPlay leaves the working tree clean. Replaces the previous "uncomment `KumoneIOS.entitlements.example` by hand" flow. (#54)
- **iOS**：CarPlay 现在从默认构建中完全移除，而不只是不签名——`UISupportsCarPlay` 与 `CPTemplateApplicationSceneSessionRoleApplication` scene 声明已移出 `ios/Config/Info.plist`，与 `com.apple.developer.carplay-audio` entitlement 一起，仅由 `make configure-carplay` 注入。覆盖文件均不纳入 git 且完全不改动 Xcode 工程，开启 CarPlay 后工作区依然干净。取代原先手动取消注释 `KumoneIOS.entitlements.example` 的流程。（#54）

### Fixed / 修复

- **iOS**: the in-app updater now saves the downloaded IPA into the app's Documents folder — findable in the Files app under On My iPhone ▸ Kumone (the app now enables file sharing) — and opens a share sheet so it can be saved or handed straight to a signing tool (全能签 / ESign / AltStore …), instead of only offering an export dialog that left users unable to locate the file. (#73, #50)
- **iOS**：应用内更新现在会把下载的 IPA 保存到 App 的 Documents 目录——可在「文件」App ▸ 我的 iPhone ▸ Kumone 里找到（已开启文件共享）——并弹出分享面板，可保存或直接导入签名工具（全能签 / ESign / AltStore 等），不再是之前那种让人找不到文件的导出弹窗。（#73，#50）

## 0.3.15 - 2026-09-03

### Added / 新增

- **iOS**: CarPlay support — strict 4-tab mirror of the App's main UI (推荐 / 精选 / 漫游 / 我的): 推荐 tab exposes 每日推荐 / 推荐歌单 / 雷达歌单 / 排行榜 / 新碟上架 / 推荐歌手; 精选 tab exposes 精品 / 热门 / 排行榜 / 官方 / 华语; 漫游 tab is a single start/skip row; 我的 tab exposes 我的音乐 (with 每日推荐 / 最近播放 / 音乐云盘 / 我喜欢的音乐) + 创建的歌单 + 收藏的歌单. Now Playing gains a 喜欢 button (always on) and a 不喜欢 / trash button (FM mode only, matching the App's FMView); ±15s skip, shuffle, and repeat commands also route through CarPlay's Now Playing buttons. CarPlay is opt-in and off by default (the audio entitlement stays commented until Apple approval). Thanks @zlfyuan (#69).
- **iOS**：新增 CarPlay 支持——严格对齐 App 主界面的 4 个 Tab（推荐 / 精选 / 漫游 / 我的）：推荐 tab 含 每日推荐 / 推荐歌单 / 雷达歌单 / 排行榜 / 新碟上架 / 推荐歌手；精选 tab 含 精品 / 热门 / 排行榜 / 官方 / 华语；漫游 tab 单按钮开始/换一首；我的 tab 含 我的音乐（含每日推荐 / 最近播放 / 音乐云盘 / 我喜欢的音乐）+ 创建的歌单 + 收藏的歌单。Now Playing 新增 喜欢按钮（始终可用）和 trash / 不喜欢按钮（仅在 FM 模式显示，对齐 App FMView）；±15秒快进快退、随机、循环按钮均已接通。CarPlay 默认关闭、需手动启用（音频授权在获批前保持注释）。感谢 @zlfyuan（#69）。

### Fixed / 修复

- **iOS**: CarPlay 漫游 tab now reflects the live playback state — a "正在漫游" row surfaces the currently playing track while FM is on, the action button toggles 换一首 / 继续漫游 with the actual isPlaying value, and the tab no longer restarts FM when paused. The CarPlay connector now subscribes to both `$isFMMode` and `$isPlaying` so the FM template refreshes whenever playback state changes.
- **iOS**：CarPlay 漫游 tab 现在会同步播放状态：FM 模式下显示"正在漫游"行（当前曲目），操作按钮随 `isPlaying` 在"换一首 / 继续漫游"之间切换，FM 暂停时点击按钮是继续而不是重启 FM。CarPlay 连接器同时订阅 `$isFMMode` 和 `$isPlaying`，播放状态变化时刷新 FM 模板。
- **iOS**: the `com.apple.developer.carplay-audio` entitlement is now left commented in `ios/Config/KumoneIOS.entitlements` by default, and a ready-to-copy template is added at `ios/Config/KumoneIOS.entitlements.example`. CarPlay activation requires the [Apple CarPlay audio capability](https://developer.apple.com/contact/carplay/) which most developer accounts are not granted; leaving the entitlement on without approval breaks real-device builds with `Entitlement ... not found and could not be included in profile`. CarPlay code and Info.plist scene configuration remain in place — once Apple approval lands, just uncomment and re-sign. README updated with the enable steps.
- **iOS**：`com.apple.developer.carplay-audio` 在 `ios/Config/KumoneIOS.entitlements` 中默认改为注释状态，并新增模板文件 `ios/Config/KumoneIOS.entitlements.example`。CarPlay 激活需要 [Apple CarPlay 音频能力](https://developer.apple.com/contact/carplay/)，多数开发者账号不会被授予；未授权时打开会导致真机签名失败（`Entitlement ... not found and could not be included in profile`）。CarPlay 实现代码与 Info.plist scene 配置保持不变——拿到 Apple 授权后取消注释重新签名即可。README 同步更新启用步骤。
- **iOS**: fixed the app launching in letterboxed compatibility mode (black bars, oversized UI) on some devices such as iPhone 15 Pro Max — the launch screen was emitted as a malformed nested `UILaunchScreen`; it is now declared flat and correctly, so the app renders at native full-screen resolution. (#71)
- **iOS**：修复部分设备（如 iPhone 15 Pro Max）以信箱模式（黑边、界面放大）启动的问题——此前 `UILaunchScreen` 被生成为嵌套的错误结构，现改为正确的扁平声明，应用按原生全屏分辨率渲染。（#71）
- **iOS**: playlist cover cards on 推荐 / 精选 no longer misalign vertically when titles wrap to two lines — the play-count badge and hover button are now overlays that don't affect the cover's layout size. Thanks @sld272 (#68).
- **iOS**：推荐 / 精选 的歌单封面卡片在标题换行时不再上下错位——播放量徽标与悬浮按钮改为不参与封面尺寸计算的 overlay。感谢 @sld272（#68）。
- **iPadOS**: Settings and Search are now reachable on iPad — gear + magnifier entries in the sidebar footer. The iPad layout previously had no Settings entry (so audio quality etc. couldn't be changed) and no working search. (#67, #59)
- **iPadOS**：iPad 现在可以打开设置和搜索——侧栏底部新增齿轮与放大镜入口。此前 iPad 布局没有设置入口（音质等无法切换）、也没有可用的搜索。（#67，#59）
- **iPadOS**: the landscape now-playing page no longer stretches its two columns edge-to-edge (cramped on the left, a wide blank gutter on the right) — the content band is capped and centred. (#62)
- **iPadOS**：横屏播放页不再把两栏铺满整个宽度（左侧拥挤、右侧大片留白）——内容区域现在限制最大宽度并居中。（#62）
- **macOS**: closing the main window (Cmd+W / red button) now hides it instead of destroying the scene, so the Dock icon always brings it back; also covers reopening after minimize and fronting the window when it is hidden behind others. Regression from the #52 single-window change. (#60, #63, #66, #70)
- **macOS**：用 Cmd+W / 红灯关闭主窗口时改为隐藏而非销毁场景，点击 Dock 图标始终能重新唤出；同时覆盖最小化后重开、以及窗口被其他窗口盖住时的前置。此为 #52 单窗口改动引入的回归。（#60、#63、#66、#70）

### Improved / 改进

- **iOS**: in the immersive now-playing page, tapping the small top-left cover while lyrics (or the queue) are shown collapses back to the full artwork — matching Apple Music. (#50)
- **iOS**：沉浸播放页在显示歌词（或队列）时，点击左上角的小封面即可收起、回到大封面视图，与 Apple Music 一致。（#50）
- **iOS**: detail-page loading skeletons unified, the FM (漫游) page scales responsively on small/landscape screens, immersive-lyrics scroll & scale are smoother, and floating player-bar / tab-bar clearance is computed more accurately. Thanks @fanyuexiang (#65).
- **iOS**：详情页加载骨架统一、FM（漫游）页在小屏/横屏自适应缩放、沉浸歌词滚动与缩放更顺滑、底部播放条 / tab bar 留白计算更准确。感谢 @fanyuexiang（#65）。

## 0.3.14 - 2026-08-29

### Added / 新增

- **iOS + macOS**: a retro vinyl record-player now-playing mode (黑胶模式) — programmatic vinyl + tonearm with swipe-to-switch. Opt in from Settings (the default stays 沉浸模式). Thanks @MikeChongCan (#55).
- **iOS + macOS**：新增黑胶唱片播放页模式（黑胶模式）——矢量唱片 + 唱臂，可滑动切换。默认仍是沉浸模式，可在设置中选择。感谢 @MikeChongCan（#55）。
- **macOS**: a "桌面歌词水平居中" toggle that locks the floating lyric capsule to the horizontal centre of the screen (vertical drag still works). (#48)
- **macOS**：新增「桌面歌词水平居中」开关，可把悬浮歌词锁定在屏幕水平中央（仍可上下拖动）。（#48）

### Fixed / 修复

- **macOS**: the desktop-lyrics button in the player bar now reflects its on/off state — it read the setting directly and never re-rendered when toggled. (#48)
- **macOS**：播放条上的桌面歌词按钮现在会正确反映开/关状态——之前直接读取设置、切换后不重绘，颜色卡住。（#48）

## 0.3.13 - 2026-08-29

### Added / 新增

- **iOS + macOS**: furigana (振假名) shown over the kanji in Japanese lyrics, composing with the karaoke wipe; romaji sokuon and some dictionary readings corrected; a 3-way 歌词注音 setting (无 / 罗马音 / 振假名). Desktop lyrics now show the annotation too (closes #45). Thanks @xyspg (#53, follow-up on #25).
- **iOS + macOS**：日文歌词汉字上方显示振假名（与逐字高亮叠加）；修正罗马音促音与部分词典读音；歌词注音改为三档设置（无 / 罗马音 / 振假名）；桌面歌词也会显示注音（修复 #45）。感谢 @xyspg（#53，#25 的后续）。

### Fixed / 修复

- **macOS**: the app launches a single main window instead of two overlapping ones, and reopens correctly from the Dock — the scene is now a single-instance `Window`. Thanks @baisensenseng (#52, fixes #58).
- **macOS**：应用启动只创建单个主窗口（不再出现两个重叠窗口），并能正确从 Dock 重开——场景改为单实例 `Window`。感谢 @baisensenseng（#52，修复 #58）。
- **iOS**: the mini-player cover no longer reloads/flashes each time you switch tabs — `CachedAsyncImage` seeds from the in-memory cache synchronously. (#46)
- **iOS**：切换 TabBar 时底部播放栏封面不再重新加载/闪烁——图片会同步从内存缓存取用。（#46）
- **iOS**: the now-playing zoom transition anchors on the mini player again instead of the screen centre (a regression from the #35 idle-platter fix). (#57)
- **iOS**：进入/退出播放页的 zoom 转场重新以迷你播放器为锚点（此前退化为屏幕中央，是 #35 修复引入的回归）。（#57）

### Improved / 改进

- **iOS**: the 精选 / 搜索 / 收藏 card lists now show two columns on iPhone (like 推荐), instead of one. (#47)
- **iOS**：精选 / 搜索 / 收藏 的卡片列表在 iPhone 上改为两列显示（与推荐一致），不再是单列。（#47）

## 0.3.12 - 2026-08-27

### Improved / 改进

- **iOS + macOS**: stronger contrast for karaoke (逐字) lyrics — unsung characters are dimmer, so the word-by-word highlight is more obvious. Only songs that have verbatim (`yrc`) lyrics show it; others keep line-level highlighting.
- **iOS + macOS**：逐字歌词（卡拉OK）对比度加强——未唱的字更暗，逐字高亮更明显。仅对有逐字歌词（`yrc`）的歌曲生效，其余保持整行高亮。

## 0.3.11 - 2026-08-27

### Added / 新增

- Karaoke (word-by-word) lyrics: when a song has verbatim (`yrc`) lyrics, the active line highlights character by character — sung characters bright, the current one fading in, the rest dim — synced live to playback. Songs without verbatim lyrics keep line-level highlighting. New setting 逐字歌词（卡拉OK）, on by default.
- 逐字歌词（卡拉OK）：当歌曲有逐字歌词（`yrc`）时，当前行会逐字高亮——已唱的字亮、正在唱的字渐亮、未唱的字暗——实时跟随播放。没有逐字歌词的歌曲保持整行高亮。设置新增「逐字歌词（卡拉OK）」，默认开启。

### Fixed / 修复

- iOS: turning off "启动时自动检查更新" now actually stops the launch update sheet — the 0.3.9 toggle's iOS gate had silently not been applied. (#42)
- iOS：关闭「启动时自动检查更新」现在真的会停掉启动时的更新弹窗——0.3.9 那个开关的 iOS 侧判断此前未生效。（#42）

## 0.3.10 - 2026-08-27

### Added / 新增

- iOS: an opt-in concise now-playing mode (简洁模式) alongside classic and immersive — focused artwork/lyrics/controls, tap-to-switch, draggable lyrics with seek, a half-screen queue, and an AirPlay entry. Default is unchanged (immersive). Thanks @AL-Pinecore (#41).
- iOS：新增可选的「简洁模式」播放页（与经典/沉浸并列）——聚焦的封面/歌词/控制、点击切换、可拖动歌词并跳转、半屏队列、AirPlay 入口。默认仍是沉浸模式。感谢 @AL-Pinecore（#41）。
- The four playing-indicator bars are now driven by the real audio spectrum (via MTAudioProcessingTap, with per-band adaptive windows); sources without a tappable stream keep the previous sine-wave animation. Thanks @XerWandeRer (#39, revisits #14).
- 「正在播放」那一行的四根柱子现在由真实音频频谱驱动（MTAudioProcessingTap，每频段自适应窗口）；无法挂载 tap 的音源保持原有的正弦波动画。感谢 @XerWandeRer（#39，重启 #14）。

### Fixed / 修复

- iOS 26: an empty translucent block no longer appears above the tab bar when nothing is playing — the mini-player accessory was always attached; it is now attached only when there is a current track. (#35)
- iOS 26：无歌曲播放时，Tab Bar 上方不再出现一个空的半透明块——迷你播放器的系统配件此前一直挂载，现在仅在有当前歌曲时才挂载。（#35）

## 0.3.9 - 2026-08-27

### Added / 新增

- Settings → 更新: a "启动时自动检查更新" toggle. Off suppresses the launch update sheet on iOS and disables Sparkle's scheduled checks on macOS; manual check still works. (#42)
- 设置 → 更新：新增「启动时自动检查更新」开关。关闭后 iOS 启动不再自动弹更新提示、macOS 停用 Sparkle 定时检查；仍可手动检查。（#42）

### Fixed / 修复

- macOS: clicking the Dock icon reopens the main window after it was closed (e.g. while desktop lyrics keeps the app running). Thanks @kitiho (#34, fixes #30).
- macOS：主窗口关闭后（例如桌面歌词让 App 常驻时）点击 Dock 图标可重新打开主窗口。感谢 @kitiho（#34，修复 #30）。
- iOS #31: the bottom mini-player text no longer turns white/unreadable after entering search — the accessory's colour scheme is pinned to the app appearance.
- iOS #31：进入搜索后底部迷你播放条文字不再变白看不清——已把该控件的配色方案固定为 App 外观。
- iOS #37: the volume slider in the now-playing page works again — a nested GeometryReader was silently swallowing the drag.
- iOS #37：播放页的音量滑轨恢复可用——此前一个嵌套的 GeometryReader 把拖动吞掉了。
- 最近播放（最近一周）now records plays: the client was sending only the `play` weblog and never the `startplay` one that writes the recent-plays list. Thanks @fanyuexiang for the root cause (#33).
- 最近播放（最近一周）现在能记录了：客户端此前只发了 `play` 打卡、从未发写入「最近播放」列表的 `startplay`。感谢 @fanyuexiang 的根因分析（#33）。
- Gray-track unblock tries 酷狗 before 酷我 — 酷我 increasingly returns a "请在酷我音乐APP播放" promo clip instead of the song, so it is now the last resort. (#44)
- 灰色歌曲解锁改为先试酷狗再试酷我——酷我越来越多返回「请在酷我音乐APP播放」的提示音而非歌曲，现降为最后备选。（#44）

### Improved / 改进

- Performance: an idle, loaded home page no longer burns ~16% CPU. MarqueeText now animates a render-server CATextLayer instead of a forever SwiftUI animation; the active lyric line is computed once and published only on change; shelves use LazyHStack. Thanks @XerWandeRer (#38).
- 性能：静止的首页不再持续占用约 16% CPU。跑马灯改为在 render server 侧的 CATextLayer 上做动画（不再是永不停止的 SwiftUI 动画）；当前歌词行集中计算、仅在换行时广播；货架改用 LazyHStack。感谢 @XerWandeRer（#38）。
- iOS: best-effort now-playing hardening (declare the media session as audio) for the "can't tap back into the app from the system Now Playing / Dynamic Island" reports, which otherwise look like an iOS 26/27-beta issue. (#36, #40)
- iOS：对「无法从系统正在播放 / 灵动岛点回 App」的问题做了尽力而为的加固（声明媒体会话为音频）；该问题很可能是 iOS 26/27 beta 的系统问题。（#36、#40）
- CI: releases can auto-bump the Homebrew cask (guarded so a missing token can't fail a release). Thanks @Goooler (#43).
- CI：发布可自动提交 Homebrew cask 版本更新（已加保护，缺 token 也不会让发布失败）。感谢 @Goooler（#43）。

## 0.3.8 - 2026-08-25

### Fixed / 修复

- macOS / iPad: after opening a card from the Home page (每日推荐, a playlist, album or artist), the sidebar looked stuck — tapping another section did nothing until you pressed Back. Those cards used closure-based `NavigationLink`s, whose pushes live in the stack's internal state rather than the bound `NavigationPath`, so the sidebar's path reset couldn't pop them (and an `.id()` reset does not work inside `NavigationSplitView` — verified on device). The Home cards now use value-based navigation, which the existing sidebar-switch reset clears correctly. (#29)
- macOS / iPad：从推荐页打开卡片（每日推荐、歌单、专辑、歌手）后，侧边栏看起来卡住——点其他分区没反应，必须先点返回。这些卡片用的是闭包式 `NavigationLink`，其压栈存在于导航栈内部状态、而非绑定的 `NavigationPath`，所以侧边栏的 path 重置弹不掉它们（而 `.id()` 重置在 `NavigationSplitView` 里无效——已在真机验证）。推荐页卡片改为值驱动导航，配合现有的侧边栏切换重置即可正确清空。（#29）

## 0.3.7 - 2026-08-25

### Fixed / 修复

- iOS 16/17: tapping the mini player did nothing — the full-screen Now Playing page never appeared. The pre-iOS-18 presentation matched the page's geometry to the mini player bar (`matchedGeometryEffect(.frame, isSource: false)`), which shrank the whole page to bar size. It now presents full-screen with a bottom slide-up (matching the pull-down-to-dismiss); iOS 18+ keeps its zoom transition. (#28, regression from #27)
- iOS 16/17：点击迷你播放条没有任何反应——全屏播放页始终弹不出来。iOS 18 以下的呈现用 `matchedGeometryEffect(.frame, isSource: false)` 把播放页的尺寸匹配到了迷你播放条，导致整页被压缩成播放条大小。现在改为全屏呈现 + 底部上滑动画（与下拉关闭方向一致）；iOS 18+ 仍保留 zoom 转场。（#28，#27 引入的回归）

## 0.3.6 - 2026-08-25

### Added / 新增

- iOS: immersive iPhone Now Playing — compact track header, synced lyrics, artwork and queue, with pull-to-dismiss and a spatial transition from the mini player (zoom on iOS 18+, matched-geometry below). A new Settings → Appearance toggle switches between the immersive and classic layouts (immersive by default). macOS is unchanged. Thanks @miloquinn (#27).
- iOS：iPhone 沉浸式播放页——紧凑信息栏、同步歌词、封面与播放队列，支持下拉关闭以及从迷你播放器进入的空间转场（iOS 18+ 用 zoom，更低版本用 matched-geometry）。设置 → 外观新增开关可在沉浸式与经典布局间切换（默认沉浸式）。macOS 不变。感谢 @miloquinn（#27）。
- iOS 26: a Liquid Glass mini player rendered as the system `tabViewBottomAccessory` — it collapses into an inline layout together with the tab bar when the list scrolls down; iOS 16–25 keep the existing custom glass bar. Thanks @miloquinn (#27).
- iOS 26：迷你播放器改用系统 `tabViewBottomAccessory` 的液态玻璃样式——列表下滑时随 Tab Bar 收纳为行内样式；iOS 16–25 继续使用现有的自定义玻璃条。感谢 @miloquinn（#27）。

### Improved / 改进

- iOS: refined the compact track list — larger artwork and row height, clearer title/artist/duration hierarchy, track numbers hidden in compact layouts, and playback state shown over the artwork; Dynamic Type preserved. Thanks @miloquinn (#27).
- iOS：精修紧凑歌曲列表——更大的封面与行高、更清晰的标题/歌手/时长层级、紧凑布局隐藏序号、封面上显示播放状态；保留动态字体适配。感谢 @miloquinn（#27）。

## 0.3.5 - 2026-08-25

### Added / 新增

- Dock menu (right-click the Dock icon): play/pause, next, previous, shuffle, a repeat submenu, and the last six places playback started from — playlists, albums, artists, daily recommendations, cloud disk, the play-record list, heartbeat mode and personal FM. Picking one reloads it and plays; heartbeat mode and personal FM are regenerated rather than resumed, since neither is a fixed list. Thanks @XerWandeRer (#24).
- Dock 菜单（右键 Dock 图标）：播放/暂停、下一首、上一首、随机播放、循环模式子菜单，以及最近播放过的 6 个来源——歌单、专辑、歌手、每日推荐、音乐云盘、最近播放、心动模式、私人漫游。点击即重新载入并播放；心动模式与私人漫游会重新生成而非恢复原队列，因为它们本就不是固定歌单。感谢 @XerWandeRer（#24）。
- Romaji above Japanese lyrics (romaji / original / translation) on the full-screen now-playing lyrics and the side lyrics panel. The hand-checked `romalrc` is used when present, otherwise an offline system transcription fills the gaps; Japanese-only, off by default (Settings → Appearance). Thanks @XerWandeRer (#25).
- 日文歌词上方显示罗马音（罗马音 / 原文 / 翻译），覆盖全屏播放页大歌词与右侧歌词面板。有人工校对的 `romalrc` 时优先使用，缺失时用系统离线转写兜底；仅日文歌触发，默认关闭（设置 → 外观）。感谢 @XerWandeRer（#25）。

### Fixed / 修复

- macOS: the window no longer grows by the sidebar's width every time the immersive now-playing page is dismissed. The window minimum was a SwiftUI content constraint, so while the now-playing page collapsed the sidebar the whole 1020pt minimum landed on the detail column; restoring the sidebar then forced the window to 1248pt. The minimum is now reduced by the sidebar width while it is collapsed. Thanks @XerWandeRer (#23, the real fix for #19).
- macOS：退出沉浸式播放页时窗口不再每次都变宽一个侧边栏的宽度。窗口最小宽度原本是 SwiftUI 内容约束，播放页折叠侧边栏时 1020pt 下限全落在详情列上，恢复侧边栏后被撑到 1248pt；现在折叠期间会减去侧边栏宽度。感谢 @XerWandeRer（#23，真正修复 #19）。
- macOS: the immersive now-playing page no longer leaves a toolbar's worth of empty space at the top — the toolbar is hidden there but SwiftUI kept reserving its safe area, pushing the close button ~68pt down. The button insets are also even now (20pt both edges). Thanks @XerWandeRer (#24).
- macOS：沉浸式播放页顶部不再多出一个工具栏高度的空白——该页隐藏了工具栏，但 SwiftUI 仍为其保留安全区域，把收起按钮推到距顶部约 68pt；按钮四边间距也统一为 20pt。感谢 @XerWandeRer（#24）。

## 0.3.4 - 2026-08-25

### Fixed / 修复

- Now Playing screen was misaligned on iPhone whenever a track was playing — content and the top-right lyrics button spilled off the right edge. The transport-control row was a fixed-width `HStack`; with the like button present it summed to ~430pt, wider than any iPhone, so it overflowed and stretched the whole layout (and its corner overlays) past the screen edge. Controls now lay out in equal-width slots that fit any device, and the page is pinned to the screen width. (#22)
- 播放界面在有歌曲播放时于 iPhone 上错位——内容和右上角歌词按钮溢出到屏幕右侧之外。底部控制条原本是固定宽度的 `HStack`，加上「喜欢」按钮后总宽约 430pt、比任何 iPhone 都宽，于是溢出并把整个布局（含四角浮层）撑到屏幕之外。现在控制按钮按等宽均分排布，可适配任意机型，并将页面钉定到屏幕宽度。（#22）

## 0.3.3 - 2026-08-25

### Improved / 改进

- iOS 16–25 glass tab bar rebuilt to match Telegram's Liquid Glass bar 1:1 (studied from telegram-ios `TabBarComponent` / `LiquidLensView`): the selection is a bar-height capsule using Telegram's own faint tint — a subtle darkening in light, a subtle lightening in dark — instead of a bright chip, and unselected items use an 80%-black filled icon + 10pt label. The pill is now **interactive**: drag it and it tracks your finger, switching tabs live and settling with a spring on release; a tap slides it there.
- iOS 16–25 玻璃 Tab Bar 按 Telegram 的 Liquid Glass 栏 1:1 重制（参照 telegram-ios 的 `TabBarComponent` / `LiquidLensView`）：选中块改为与栏等高的胶囊、采用 Telegram 同款的淡淡着色（浅色下轻微压暗、深色下轻微提亮），不再是过亮的方块；未选中项用 80% 黑的填充图标 + 10pt 文字。选中滑块现在**可交互**：拖动它会跟随手指在标签间滑动、实时切换页面，松手后以弹簧动画归位；点按则滑动过去。

## 0.3.2 - 2026-08-25

### Fixed / 修复

- iOS in-app update no longer tries to "detect" TrollStore. The previous detection (via `canOpenURL` / `LSApplicationProxy`) gave false negatives — reporting "TrollStore not detected" on devices that clearly had it and had URL schemes enabled. Following Dopamine, the update sheet now always offers a one-tap **自动安装（TrollStore）** that fires `apple-magnifier://install?url=…` directly (`open` needs no scheme whitelisting), with a manual **下载 IPA** fallback for other sideloaders.
- iOS 应用内更新不再「检测」TrollStore。之前用 `canOpenURL` / `LSApplicationProxy` 检测会误判——明明装了巨魔、也开了 URL Scheme，却提示「未检测到 TrollStore」。参照 Dopamine，更新弹窗现在始终提供一键 **自动安装（TrollStore）**，直接唤起 `apple-magnifier://install?url=…`（`open` 无需 scheme 白名单），并保留 **下载 IPA** 手动侧载入口。

### Improved / 改进

- iOS 16–25 glass tab bar now matches the iOS 26 native Liquid Glass bar 1:1: a near-full-width frosted capsule, filled primary-colour icons (accent on the selected tab), and a subtle sliding lighter-glass pill — replacing the earlier bright, oversized chip and washed-out grey icons.
- iOS 16–25 玻璃 Tab Bar 现在与 iOS 26 原生 Liquid Glass 栏 1:1 对齐：接近满宽的磨砂胶囊、填充的主色图标（选中项为强调色）、低调滑动的浅玻璃选中块——取代之前过亮过大的方块与灰扁的图标。

## 0.3.1 - 2026-08-25

### Fixed / 修复

- iOS 16–25: removed the duplicate system tab bar that was showing behind the glass tab bar. The pre-26 layout no longer hosts a `TabView` (each tab is a persistent `NavigationStack` shown/hidden in place), so there is now exactly one tab bar.
- iOS 16–25：修复玻璃 Tab Bar 背后还叠着一个系统原生 Tab Bar 的问题。26 以下的布局不再使用 `TabView`（每个标签为常驻的 `NavigationStack`，就地显隐），现在只有一个 Tab Bar。

### Improved / 改进

- iOS 16–25 glass tab bar: the selected tab now sits on a brighter, dimensional glass chip — a Telegram-style continuous-rounded squircle with a specular highlight, hairline rim, and soft shadow — that clearly lifts off the bar, instead of the previous flat wash.
- iOS 16–25 玻璃 Tab Bar：选中项改为更明亮、有立体感的玻璃方块——Telegram 风格的连续圆角方块，带高光、细描边与柔和投影——明显浮于栏面，不再是之前扁平的一层。

## 0.2.8 - 2026-08-25

### Added / 新增

- AirPlay: the now-playing page (and the macOS player bar) gain a system route picker for sending audio to AirPlay / Bluetooth devices; playback is audio-only, so it routes sound instead of mirroring the screen (#20)
- AirPlay：播放页（及 macOS 播放条）新增系统输出设备选择器，可将音频投送到 AirPlay / 蓝牙设备；由于是纯音频播放，只路由声音而非镜像屏幕（#20）

## 0.3.0 - 2026-08-25

### Added / 新增

- iOS 16 support: the minimum iOS version is lowered from 17 to 16 (iPhone 8 / X and later). The Observation-based state layer was rewritten to classic `ObservableObject`, with the high-frequency playback position split into its own `PlaybackClock` so only the scrubbers and lyrics re-render per tick — everything else is unaffected. macOS behavior is unchanged.
- Liquid Glass tab bar on iOS: iOS 26+ uses the native glass tab bar; iOS 16–25 gets a Telegram-style simulated glass bar (blurred material capsule with an edge highlight, hairline rim, and soft shadow).
- iOS 16 支持：最低 iOS 版本从 17 降到 16（iPhone 8 / X 及之后机型）。基于 Observation 的状态层重写为经典 `ObservableObject`，并把高频播放进度拆到独立的 `PlaybackClock`，每秒跳动只重绘进度条与歌词，其余视图不受影响；macOS 行为不变。
- iOS 玻璃 Tab Bar：iOS 26+ 使用系统原生玻璃 Tab Bar；iOS 16–25 使用 Telegram 风格的仿制玻璃（材质模糊胶囊 + 边缘高光 + 细描边 + 柔和投影）。

### Improved / 改进

- Redesigned the phone-code login form (rounded card-style input rows) and added a notice that SMS login may be blocked by risk control — QR sign-in is recommended.
- 重新设计手机验证码登录表单（圆角卡片式输入行），并提示短信登录可能被风控拦截、推荐使用扫码登录。

## 0.2.7 - 2026-08-25

### Added / 新增

- iOS in-app auto-update for TrollStore devices (Dopamine-style): checks GitHub on launch and from Settings → About → Check for Updates, shows a circular download-progress ring, and hands the IPA to TrollStore via `apple-magnifier://install?url=` for one-tap install; plain sideloads fall back to opening the release page (README documents the TrollStore requirement)
- iOS 应用内自动更新（针对 TrollStore / 巨魔设备，参考 Dopamine）：启动时与「设置 → 关于 → 检查更新」查询 GitHub，带圆环下载进度，并通过 `apple-magnifier://install?url=` 移交 TrollStore 一键安装；普通侧载则降级为打开发布页（README 已注明仅限 TrollStore）

## 0.2.6 - 2026-08-25

### Fixed / 修复

- SMS login called endpoints that do not exist (`/sms/sendcode`, `/login/cellphone`); now uses the real ones from upstream — `/api/sms/captcha/sent` and `/api/w/login/cellphone` — with the required fields
- iOS: opening an album/artist from Collections misrouted (went back to Collections, showed the target only after going back) — library navigation is now fully value-based (#13)
- Gray-track unblocking was fully broken on iOS: the App Transport Security cleartext exception was set via a nonexistent build setting and never shipped, so the HTTP third-party sources were blocked; ATS now ships correctly and Kuwo/Kugou use HTTPS where possible (#15)
- The now-playing page merged shuffle and repeat into one button, making it impossible to turn shuffle on; they are now separate controls (#18)
- macOS: Home/Explore content no longer widens after closing the now-playing page (#19, contributed by @baisensenseng)
- 短信登录调用了不存在的接口（`/sms/sendcode`、`/login/cellphone`）；现改为上游实际使用的 `/api/sms/captcha/sent` 与 `/api/w/login/cellphone`，并带上必需字段
- iOS：从「我的收藏」点开专辑/歌手会路由错乱（先回到收藏页、返回后才显示目标）—— 音乐库导航现已全部改为值式路由（#13）
- iOS 灰色歌曲解锁完全失效：App Transport Security 明文例外被写成了不存在的构建设置、从未生效，导致 HTTP 第三方音源被拦；现 ATS 正确打包，酷我 / 酷狗尽量走 HTTPS（#15）
- 播放页把随机和循环合并成了一个按钮，导致无法开启随机播放；现拆为两个独立控制（#18）
- macOS：关闭播放页后首页/精选内容不再变宽（#19，由 @baisensenseng 贡献）

## 0.2.5 - 2026-08-23

### Added / 新增

- Phone number + SMS code login, alongside QR (single-device iOS users no longer need a second phone) (#10)
- QR login survives app switching: polling tolerates background network errors and resumes when you return — screenshot the QR, scan it from your photo library in the official app, come back (#10)
- iOS: Settings → About → Check for Updates looks up the latest GitHub release and links to it; README documents sideload install and update (#9)
- 手机号 + 短信验证码登录，与扫码并列（iOS 单设备用户不再需要第二台手机）（#10）
- 扫码登录支持切换 App：轮询容忍后台断网并在回到前台时续上 —— 截图二维码、去官方 App 相册识别、再回来即可（#10）
- iOS：设置 → 关于 → 检查更新 会查询 GitHub 最新版本并给出下载链接；README 补充侧载安装与更新说明（#9）

### Fixed / 修复

- The last song of a list (e.g. Daily Recommendations) could be hidden behind the player bar; pages now reserve the clearance explicitly instead of relying on safe-area padding, which was unreliable inside navigation stacks (#12)
- Hovering the feature cards / shelf cards on Home no longer clips the enlarged card at the top and bottom (#11)
- 列表最后一首（如每日推荐）可能被播放条遮住的问题；页面改为显式预留净空，不再依赖导航栈内不可靠的安全区内边距（#12）
- 首页功能卡片 / 货架卡片 hover 放大时上下不再被裁切（#11）

## 0.2.4 - 2026-08-23

### Improved / 改进

- The iOS deployment target is lowered from 18.0 to 17.0 (iPhone XS and later); iOS 18-only APIs now have iOS 17 fallbacks. iOS 16 is not feasible — the app's state layer is built on the Observation framework, which requires iOS 17
- iOS 最低系统要求从 18.0 降至 17.0（iPhone XS 及之后机型均可安装）；iOS 18 专属 API 已补 iOS 17 回退。iOS 16 不可行 —— 应用状态层基于 Observation 框架，其最低要求即 iOS 17

## 0.2.3 - 2026-08-22

### Fixed / 修复

- iOS playback now resumes automatically after audio interruptions (phone calls, WeChat voice messages) end; playback also pauses when headphones are unplugged
- The artwork was clipped in iPhone landscape on the now-playing page; it now scales to the display height
- Lock-screen artwork is now served at 1024px so the tap-to-fullscreen presentation engages
- iOS 音频被打断（来电、微信语音等）结束后现在会自动恢复播放；拔出耳机时自动暂停
- iPhone 横屏下播放页封面显示不全的问题；封面现随屏幕高度自适应缩放
- 锁屏封面改为 1024px 高清图，点按全屏展示可正常触发

### Added / 新增

- The compact now-playing page fills the gap between the artwork and the controls with three auto-scrolling synced lyric lines; tap them (or the top-right button) for the full lyrics page
- 紧凑播放页在封面与控制键之间新增三行自动滚动的同步歌词，点击歌词（或右上角按钮）进入全屏歌词页

## 0.2.2 - 2026-08-22

### Fixed / 修复

- The iOS app icon never showed — the icon set contained no image; the gold-spiral icon is now rendered from the shared artwork with the same composition as macOS
- The iOS Home Screen name showed "KumoneIOS" (`PRODUCT_DISPLAY_NAME` is not a real build setting); it now displays "Kumone" via `CFBundleDisplayName`
- iOS 图标一直不显示的问题（图标集里没有任何图片）；现从共享素材按 macOS 相同构图渲染金色旋涡图标
- iOS 主屏名称显示为「KumoneIOS」的问题（`PRODUCT_DISPLAY_NAME` 并非有效构建设置）；现通过 `CFBundleDisplayName` 显示为「Kumone」

### Improved / 改进

- The iOS bundle identifier is now `sb.moe.kumone`, distinct from the macOS app (whose identifier stays unchanged so Sparkle updates keep working)
- iOS 的 bundle ID 改为 `sb.moe.kumone`，与 macOS 区分（macOS 的 bundle ID 保持不变，确保 Sparkle 升级不受影响）

## 0.2.1 - 2026-08-22

### Added / 新增

- Now Playing gains a like command: the hearted state syncs with the app and can be toggled from CarPlay / Control Center contexts
- 系统 Now Playing 接入「喜欢」：红心状态与 App 内双向同步，可在 CarPlay / 控制中心相关场景切换

### Fixed / 修复

- iOS audio stopped when the app left the foreground: `INFOPLIST_KEY_UIBackgroundModes` is not a real build setting and was silently ignored, so the built Info.plist had no background-audio declaration; it now comes from a partial Info.plist merged into the generated one
- iOS 应用退到后台后音频停止的问题：`INFOPLIST_KEY_UIBackgroundModes` 并非有效构建设置、被静默忽略，构建产物缺少后台音频声明；现改由部分 Info.plist 与自动生成内容合并提供

## 0.2.0 - 2026-08-21

### Added / 新增

- iOS and iPadOS support: cross-platform core (KumoneCore), adaptive layouts for compact and regular widths, and an `ios/` app workspace (#5, contributed by @MikeChongCan)
- Every release now ships an unsigned iOS IPA alongside the macOS build (sideload with your own signing)
- The macOS build is now Universal 2 — Intel Macs are supported (#7)
- iOS 与 iPadOS 支持：跨平台核心（KumoneCore）、紧凑/常规宽度自适应布局，以及 `ios/` 应用工程（#5，由 @MikeChongCan 贡献）
- 每次发版现在会同时附带无签名的 iOS IPA（自行签名侧载）
- macOS 构建改为 Universal 2，支持 Intel Mac（#7）

### Fixed / 修复

- Toolbar availability check missed the iOS clause, breaking the iOS build against the iOS 18 target
- Player bar's bottom fade no longer bleeds over the sidebar's corner
- The iOS app-shell Xcode project was silently excluded by .gitignore; it is now reconstructed via XcodeGen (`ios/project.yml`) and checked in, with the missing launch-screen key added so the app no longer letterboxes
- The sidebar divider's resize cursor no longer leaks onto the immersive now-playing page (#6)
- 工具栏可用性判断缺少 iOS 条件，导致 iOS 18 目标编译失败的问题
- 播放条底部渐变不再溢出覆盖侧边栏底角
- iOS app 壳工程曾被 .gitignore 静默排除；现改由 XcodeGen（`ios/project.yml`）生成并入库，并补上缺失的启动屏声明，App 不再上下黑边
- 侧边栏分隔条的拖拽光标不再泄漏到沉浸播放页上（#6）

### Improved / 改进

- Player chrome clearance is now derived from shared layout constants instead of scattered magic numbers
- The Home page no longer shows a sign-in card for anonymous users; the login entry lives only in the sidebar / 我的 tab
- 播放条净空高度改由共享布局常量推导，替代分散的魔数
- 未登录时首页不再显示登录卡片，登录入口仅保留在侧边栏 / 「我的」中

## 0.1.9 - 2026-08-17

### Fixed / 修复

- Scrolling long playlists could loop endlessly around the middle and never reach the bottom — caused by nested lazy stacks fighting over height estimation; list pages now use a plain outer container with lazy rows and fixed row heights (#3)
- The player bar and lyrics/queue panels now persist across page navigation instead of re-attaching per page (#4, contributed by @sld272)
- 长歌单滚动到中部时可能无限循环、无法到达底部的问题 —— 嵌套懒加载容器的高度估算互相干扰所致；列表页改为普通外层容器 + 懒加载行 + 固定行高（#3）
- 播放条与歌词/队列面板改为跨页面持久化，不再随页面切换重新挂载（#4，由 @sld272 贡献）

## 0.1.8 - 2026-08-17

### Added / 新增

- Desktop lyrics (LyricsX-style): a floating, always-on-top lyric line with translation, toggled from the player bar or Settings; draggable with center snapping, position persisted, excluded from screenshots, visible across all Spaces and full-screen apps
- 桌面歌词（LyricsX 风格）：悬浮置顶显示当前歌词与翻译，播放条或设置中开关；可拖动（带中线磁吸）、位置持久化、不出现在截图中、所有空间与全屏应用上可见

## 0.1.7 - 2026-08-16

### Fixed / 修复

- The like button in the player bar never actually rendered — the marquee title column pushed it out of the fixed-width section; it now always shows whenever a track is loaded
- 播放条的红心按钮此前从未真正显示（跑马灯标题列把它挤出了固定宽度区域）；现在只要有歌曲加载就始终显示

### Improved / 改进

- Release notes are now structured by change category with English and Chinese stacked under each section (GitHub Releases and Sparkle update notes)
- 更新说明改为按变更分类组织，每节内英文在上、中文在下（GitHub Release 与 Sparkle 更新弹窗同步生效）

## 0.1.6 - 2026-08-16

### Improved / 改进

- The "+" button next to Created Playlists now anchors to the trailing edge aligned with the playlist rows, independent of header text length in any language
- 「创建的歌单」的加号按钮改为尾部锚定并与歌单行右缘对齐，位置不再受各语言标题长度影响

## 0.1.5 - 2026-08-16

### Added / 新增

- Radar Playlists section on Home (Personal Radar / Chinese / Western / Japanese — personalized per account)
- English localization; the app follows the system language
- 首页「雷达歌单」专区（私人雷达 / 华语 / 欧美 / 日系，按账号个性化生成）
- 英文界面，App 跟随系统语言

### Fixed / 修复

- Cloud Disk always showed "no songs" — the real API nests song data under `privateCloud`/`simpleSong` and serves numeric quota fields, which broke decoding
- 音乐云盘始终显示「没有歌曲」的问题（真实接口把歌曲数据嵌在 `privateCloud`/`simpleSong` 里、容量字段为数字，导致解码失败）

## 0.1.4 - 2026-08-16

### Fixed / 修复

- New accounts (or accounts with little listening history) got a raw decoding error on the Daily Recommendations page because the API returns `data: null`; related endpoints (Personal FM, Heartbeat Mode, Cloud Disk) hardened the same way
- 新账号或听歌历史不足时，每日推荐接口返回空数据（`data: null`）导致页面报「数据解析失败」的问题；相关接口（私人漫游、心动模式、云盘）同步加固

### Improved / 改进

- Daily Recommendations now shows a friendly empty state, and decoding errors no longer surface raw error details to the user
- 每日推荐无数据时显示友好的空状态提示；解析错误不再向用户展示原始错误详情

## 0.1.3 - 2026-08-16

### Fixed / 修复

- "Play All" on a playlist failed silently (and the player bar never appeared) when every track was gray; it now matches the track list behavior and keeps gray tracks when unblocking is enabled (#1)
- 歌单「播放全部」在整单灰色歌曲时静默失败、播放条不出现的问题（现在与列表行为一致，解锁开启时保留灰色歌曲）（#1）

### Improved / 改进

- The player bar is now always visible with a placeholder idle state, removing the first-play layout jump (#1)
- 播放条改为常驻：未播放时显示占位状态，消除首次播放时的布局跳动，也不再遮挡列表底部（#1）

## 0.1.2 - 2026-08-16

### Improved / 改进

- The window toolbar (sidebar toggle, page title, search field) is hidden while the immersive now-playing page is open
- Tightened the sidebar's leading insets for a more compact navigation and playlist list
- 沉浸播放页打开时隐藏窗口工具栏（侧边栏折叠按钮、页面标题与搜索框不再露出）
- 收紧侧边栏行的左侧留白，导航与歌单列表更紧凑

## 0.1.1 - 2026-08-16

### Fixed / 修复

- Switching back to Home from other pages jittered the sidebar and flashed skeletons (Home and Explore page state is now kept across sidebar switches, no reloading)
- 从每日推荐等页面切回推荐时，侧边栏抖动、首页闪骨架屏的问题（首页与精选的页面状态现在跨切换保留，不再重复加载）

## 0.1.0 - 2026-08-16

### Added / 新增

- First public release
- QR code login with locally persisted, auto-refreshed cookies
- Home: daily recommendations, Personal FM, Heartbeat Mode, recommended playlists, charts, new albums, recommended artists
- Explore: category playlists with infinite scrolling
- Playback: Standard to Hi-Res quality, shuffle / repeat, play queue, gray track detection with third-party source unblocking
- Immersive now-playing page: artwork-tinted gradient backdrop with large synced lyrics
- Library: liked songs, playlists, albums, artists, recently played, cloud disk
- Search: aggregate / songs / artists / albums / playlists
- System integration: media keys, Control Center Now Playing, scrobbling
- Built-in Sparkle automatic updates
- 首个公开版本
- 扫码登录，Cookie 本地持久化、自动续期
- 推荐页：每日推荐、私人漫游、心动模式、推荐歌单、排行榜、新碟上架、推荐歌手
- 精选页：分类歌单无限滚动
- 播放：标准 ~ Hi-Res 音质、随机 / 循环、播放队列、灰色歌曲识别与第三方音源解锁
- 沉浸播放页：封面取色渐变背景、大字同步歌词
- 音乐库：喜欢的音乐、歌单、专辑、歌手、最近播放、音乐云盘
- 搜索：综合 / 单曲 / 歌手 / 专辑 / 歌单
- 系统集成：媒体键、控制中心 Now Playing、听歌打卡
- 内置 Sparkle 自动更新
