import assert from 'node:assert/strict'
import { existsSync } from 'node:fs'
import { readFile } from 'node:fs/promises'
import { stripTypeScriptTypes } from 'node:module'
import test from 'node:test'
import { runInNewContext } from 'node:vm'

const readSource = (path: string) => readFile(new URL(path, import.meta.url), 'utf8')

const loadModuleSource = async(relativePath: string, context: Record<string, unknown>, entry: string) => {
  const source = stripTypeScriptTypes(await readSource(relativePath))
    .replace(/^import [\s\S]*? from '[^']+'\r?\n/gm, '')
    .replace(/^export default /gm, 'const setup = ')
    .replace(/^export /gm, '')
  return runInNewContext(source + '\n' + entry, context)
}

void test('Windows updates use a validated dynamic feed and surface unavailable downloads', async() => {
  const source = await readSource('../src/main/modules/winMain/autoUpdate.ts')

  assert.match(source, /net\.fetch\(MUSIC_WINDOWS_RELEASE_API_URL\)/)
  assert.match(source, /typeof release\.feed_url != 'string'/)
  assert.match(source, /feedUrl\.protocol != 'https:'/)
  assert.match(source, /autoUpdater\.setFeedURL\(\{ provider: 'generic', url: feedUrl\.toString\(\) \}\)/)
  assert.match(source, /Automatic updates are unavailable for this installation\./)
  assert.match(source, /void autoUpdater\.downloadUpdate\(\)\.catch\(\(\) => \{\}\)/)
})

void test('the close shortcut, close confirmation, and both Music protocols remain wired', async() => {
  const [windowIndex, eventListener, constants, app, deeplink, defaultSetting, closeModal] = await Promise.all([
    readSource('../src/main/modules/winMain/index.ts'),
    readSource('../src/renderer/core/useApp/useEventListener.ts'),
    readSource('../src/common/constants.ts'),
    readSource('../src/main/app.ts'),
    readSource('../src/renderer/core/useApp/useDeeplink/index.ts'),
    readSource('../src/common/defaultSetting.ts'),
    readSource('../src/renderer/components/layout/CloseConfirmModal.vue'),
  ])

  assert.match(windowIndex, /case HOTKEY_COMMON\.close\.action:\s+closeWindow\(\)/)
  assert.doesNotMatch(windowIndex, /case HOTKEY_COMMON\.close\.action:\s+quitApp\(\)/)
  assert.match(eventListener, /key_event\.on\(HOTKEY_COMMON\.close\.action, closeWindow\)/)
  assert.doesNotMatch(eventListener, /key_event\.on\(HOTKEY_COMMON\.close\.action, quitApp\)/)
  assert.match(constants, /visoncubemusic/)
  assert.match(app, /const protocols = \['visoncubemusic', 'lxmusic'\]/)
  assert.match(deeplink, /\^\(\?:lxmusic\|visoncubemusic\)/)
  assert.match(defaultSetting, /'common\.closeAction':\s*'ask'/)
  assert.match(closeModal, /sendCloseAction/)
})

void test('router view mounts after #view is in the DOM and VisonCube brand UI remains wired', async() => {
  const [view, modal, searchList, account, aside, toolbar, app, tray, buildPack, pkg] = await Promise.all([
    readSource('../src/renderer/components/layout/View.vue'),
    readSource('../src/renderer/components/material/Modal.vue'),
    readSource('../src/renderer/views/List/MusicList/components/SearchList.vue'),
    readSource('../src/renderer/views/Account/index.vue'),
    readSource('../src/renderer/components/layout/Aside/index.vue'),
    readSource('../src/renderer/components/layout/Toolbar/index.vue'),
    readSource('../src/renderer/App.vue'),
    readSource('../src/main/modules/tray.ts'),
    readSource('../build-config/build-pack.js'),
    readSource('../package.json'),
  ])

  assert.match(view, /<router-view v-if="isMounted"/)
  assert.match(view, /onMounted\(\(\) => \{\s*isMounted\.value = true/)
  assert.match(modal, /<teleport v-if="showModal" :to="teleportTarget">/)
  assert.match(modal, /document\.querySelector\(this\.teleport\) \? this\.teleport : '#root'/)
  assert.match(searchList, /<teleport v-if="isShow" :to="teleportTarget">/)
  assert.doesNotMatch(account, /visoncube-music-logo\.png/)
  assert.match(account, /wordmarkMain/)
  assert.match(account, /showPassword/)
  assert.match(account, /@auth-radius:\s*12px/)
  assert.match(aside, /logoAccent/)
  assert.match(toolbar, /logoAccent/)
  assert.match(app, /classList\.toggle\('auth-window', !loggedIn\)/)
  assert.match(tray, /tray_music/)
  assert.match(tray, /defaultTip = 'VisonCube Music'/)
  assert.match(buildPack, /appId:\s*'com\.visoncube\.music\.desktop'/)
  assert.match(buildPack, /productName:\s*'VisonCube Music'/)
  assert.doesNotMatch(buildPack, /qrc_decode\.node/)
  assert.match(pkg, /"electron":\s*"\^43\.8\.13"/)
  assert.match(pkg, /"better-sqlite3":\s*"\^13\.2\.0"/)
  assert.match(pkg, /"postinstall":\s*"node build-config\/postinstall\.js"/)

  const [icons, indexHtml, backup, share, listWorker, musicWorker, sdkOptions, versionJson] = await Promise.all([
    readSource('../src/renderer/components/layout/Icons.vue'),
    readSource('../src/renderer/index.html'),
    readSource('../src/renderer/views/Setting/components/SettingBackup.vue'),
    readSource('../src/renderer/views/List/MyList/useShare.ts'),
    readSource('../src/renderer/worker/main/list.ts'),
    readSource('../src/renderer/worker/main/music.ts'),
    readSource('../src/renderer/utils/musicSdk/options.js'),
    readSource('../publish/version.json'),
  ])
  assert.equal(existsSync(new URL('../src/main/utils/winLegacy.ts', import.meta.url)), false)
  assert.equal(existsSync(new URL('../.github/workflows/publish-version-info.yml', import.meta.url)), false)
  assert.equal(existsSync(new URL('../doc/images/app.png', import.meta.url)), false)
  assert.doesNotMatch(icons, /id="icon-logo"/)
  assert.doesNotMatch(indexHtml, /logo-path-1/)
  assert.doesNotMatch(backup, /lx_datas_v2|lx_setting_v2|lx_list/)
  assert.match(backup, /visoncube_music_datas_v2\.lxmc/)
  assert.match(share, /visoncube_music_list_part_/)
  assert.match(listWorker, /visoncube_music_list_/)
  assert.match(musicWorker, /visoncube_music_temp/)
  assert.match(sdkOptions, /VisonCube-Music request/)
  assert.doesNotMatch(versionJson, /落雪|洛雪|lx-music-desktop|lx-music-mobile/)
  assert.doesNotMatch(pkg, /一个免费的音乐查找助手/)
  assert.match(pkg, /"description":\s*"VisonCube Music 音乐播放器"/)
})

void test('core playback, playlist, lyric, search, and matching remain intact', async() => {
  const [
    common, publishUtils, kgList, txList, wySearchSrc, txSearchSrc, txLyricSrc, txQrcSrc,
    mgPicSrc, mgSongIdSrc, mgLyricSrc, mediaSessionSrc, musicUtilsSrc, ipcSrc,
  ] = await Promise.all([
    readSource('../src/common/utils/common.ts'),
    readSource('../publish/utils/index.js'),
    readSource('../src/renderer/utils/musicSdk/kg/songList.js'),
    readSource('../src/renderer/utils/musicSdk/tx/songList.js'),
    readSource('../src/renderer/utils/musicSdk/wy/musicSearch.js'),
    readSource('../src/renderer/utils/musicSdk/tx/musicSearch.js'),
    readSource('../src/renderer/utils/musicSdk/tx/lyric.js'),
    readSource('../src/renderer/utils/musicSdk/tx/qrcDecode.js'),
    readSource('../src/renderer/utils/musicSdk/mg/pic.js'),
    readSource('../src/renderer/utils/musicSdk/mg/songId.js'),
    readSource('../src/renderer/utils/musicSdk/mg/lyric.js'),
    readSource('../src/renderer/core/useApp/usePlayer/useMediaSessionInfo.ts'),
    readSource('../src/renderer/core/music/utils.ts'),
    readSource('../src/renderer/utils/ipc.ts'),
  ])

  for (const source of [common, publishUtils]) {
    assert.match(source, /KiB/)
    assert.match(source, /MiB/)
    assert.match(source, /GiB/)
    assert.match(source, /TiB/)
  }
  assert.match(kgList, /getListDetailByGcidChain/)
  assert.match(txList, /name: '推荐'/)
  assert.match(txList, /getRecommendList\(page\)/)
  assert.match(wySearchSrc, /\/api\/search\/song\/page/)
  assert.doesNotMatch(wySearchSrc, /simpleSongData/)
  assert.match(txSearchSrc, /DoSearchForQQMusicDesktop/)
  assert.match(txSearchSrc, /getSearchId\(\)/)
  assert.match(txLyricSrc, /decodeQrc/)
  assert.match(txQrcSrc, /export const decodeQrc/)
  assert.match(mgPicSrc, /getMusicInfo\(songInfo\.songmid\)/)
  assert.match(mgSongIdSrc, /getMusicInfo\(mInfo\.songmid\)/)
  assert.match(mgLyricSrc, /getMusicInfo\(songInfo\.songmid\)/)
  // Core playback & SMTC baseline checks
  assert.match(mediaSessionSrc, /Silence02s\.mp3/)
  assert.doesNotMatch(mediaSessionSrc, /playerPreparing/)
  assert.doesNotMatch(musicUtilsSrc, /PLAY_QUALITY_FALLBACK_ORDER/)
  assert.doesNotMatch(ipcSrc, /unwrapIpcError/)

  const wySearch = await loadModuleSource('../src/renderer/utils/musicSdk/wy/musicSearch.js', {
    sizeFormate: (size: number) => `${size}B`,
    formatPlayTime: (sec: number) => `00:${Math.trunc(sec)}`,
    eapiRequest: () => ({ promise: Promise.resolve({ body: {} }) }),
  }, 'setup')
  const wyList = wySearch.handleResult([{
    baseInfo: {
      id: 1001,
      name: '测试歌曲',
      dt: 180000,
      ar: [{ name: '测试歌手' }],
      al: { id: 2001, name: '测试专辑', picUrl: 'https://example.test/wy.jpg' },
      privilege: { maxBrLevel: 'standard', maxbr: 128000 },
      l: { size: 1024 },
    },
  }])
  assert.equal(wyList.length, 1)
  assert.equal(wyList[0].songmid, 1001)

  const kgSearch = await loadModuleSource('../src/renderer/utils/musicSdk/kg/musicSearch.js', {
    httpFetch: () => ({ promise: Promise.resolve({ body: {} }) }),
    decodeName: (s: string) => s,
    formatPlayTime: () => '03:00',
    sizeFormate: () => '3MB',
    formatSingerName: () => '歌手',
  }, 'setup')
  const kgItem = kgSearch.filterData({
    OriSongName: '东北民谣',
    Suffix: '(完整版)',
    SongName: '东北民谣',
    AlbumName: '平凡的一天',
    AlbumID: 'alb1',
    Audioid: 'aud1',
    MixSongID: 'mix9988',
    Duration: 180,
    FileHash: 'hash1',
    FileSize: 1024,
    HQFileSize: 0,
    SQFileSize: 0,
    ResFileSize: 0,
    Singers: [{ name: '毛不易' }],
  })
  assert.equal(kgItem.name, '东北民谣 (完整版)')
  assert.equal(kgItem.albumAudioId, 'mix9988')

  const tools = await loadModuleSource('../src/common/utils/tools.ts', {}, '({ toNewMusicInfo, toOldMusicInfo })')
  const newInfo = tools.toNewMusicInfo(kgItem)
  assert.equal(newInfo.meta.albumAudioId, 'mix9988')
  assert.equal(tools.toOldMusicInfo(newInfo).albumAudioId, 'mix9988')

  const versionCharsMod = await loadModuleSource('../src/renderer/utils/musicSdk/versionChars.ts', {}, 'versionChars')
  const makeCandidate = (id: string, name: string, interval: string) => ({
    source: 'kw',
    songmid: id,
    name,
    singer: '毛不易',
    albumName: '平凡的一天',
    interval,
  })
  const sdk = await loadModuleSource('../src/renderer/utils/musicSdk/index.js', {
    versionChars: versionCharsMod,
    supportQuality: {},
    kw: { musicSearch: { search: async() => ({ list: [
      makeCandidate('live', '东北民谣 (Live)', '03:01'),
      makeCandidate('inst', '东北民谣 (伴奏)', '03:00'),
      makeCandidate('ok5', '东北民谣', '03:05'),
      makeCandidate('bad6', '东北民谣', '03:06'),
    ] }) } },
    kg: { musicSearch: { search: async() => ({ list: [] }) } },
    tx: { musicSearch: { search: async() => ({ list: [] }) } },
    wy: { musicSearch: { search: async() => ({ list: [] }) } },
    mg: { musicSearch: { search: async() => ({ list: [] }) } },
    bd: {},
    xm: {},
  }, 'setup')
  const matched = await sdk.findMusic({
    name: '东北民谣',
    singer: '毛不易',
    albumName: '平凡的一天',
    interval: '03:00',
    source: 'tx',
  })
  assert.deepEqual(Array.from(matched.map((item: { songmid: string }) => item.songmid)), ['ok5'])
})
