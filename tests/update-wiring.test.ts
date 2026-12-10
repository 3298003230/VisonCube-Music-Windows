import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import { readFile } from 'node:fs/promises'
import { stripTypeScriptTypes } from 'node:module'
import test from 'node:test'
import { runInNewContext } from 'node:vm'

const readSource = (path: string) => readFile(new URL(path, import.meta.url), 'utf8')

void test('Windows updates use a validated dynamic feed and surface unavailable downloads', async() => {
  const source = await readSource('../src/main/modules/winMain/autoUpdate.ts')

  assert.match(source, /net\.fetch\(MUSIC_WINDOWS_RELEASE_API_URL\)/)
  assert.match(source, /typeof release\.feed_url != 'string'/)
  assert.match(source, /feedUrl\.protocol != 'https:'/)
  assert.match(source, /autoUpdater\.setFeedURL\(\{ provider: 'generic', url: feedUrl\.toString\(\) \}\)/)
  assert.match(source, /Automatic updates are unavailable for this installation\./)
  assert.match(source, /void autoUpdater\.downloadUpdate\(\)\.catch\(\(\) => \{\}\)/)
})

void test('the close shortcut and both Music protocols use the shared window and deeplink paths', async() => {
  const [windowIndex, eventListener, constants, app, deeplink] = await Promise.all([
    readSource('../src/main/modules/winMain/index.ts'),
    readSource('../src/renderer/core/useApp/useEventListener.ts'),
    readSource('../src/common/constants.ts'),
    readSource('../src/main/app.ts'),
    readSource('../src/renderer/core/useApp/useDeeplink/index.ts'),
  ])

  assert.match(windowIndex, /case HOTKEY_COMMON\.close\.action:\s+closeWindow\(\)/)
  assert.doesNotMatch(windowIndex, /case HOTKEY_COMMON\.close\.action:\s+quitApp\(\)/)
  assert.match(eventListener, /key_event\.on\(HOTKEY_COMMON\.close\.action, closeWindow\)/)
  assert.doesNotMatch(eventListener, /key_event\.on\(HOTKEY_COMMON\.close\.action, quitApp\)/)
  assert.match(constants, /visoncubemusic/)
  assert.match(app, /const protocols = \['visoncubemusic', 'lxmusic'\]/)
  assert.match(deeplink, /\^\(\?:lxmusic\|visoncubemusic\)/)
})

void test('stable upstream playlist fixes and IEC size units remain wired', async() => {
  const [common, publishUtils, kg, tx] = await Promise.all([
    readSource('../src/common/utils/common.ts'),
    readSource('../publish/utils/index.js'),
    readSource('../src/renderer/utils/musicSdk/kg/songList.js'),
    readSource('../src/renderer/utils/musicSdk/tx/songList.js'),
  ])

  for (const source of [common, publishUtils]) {
    assert.match(source, /KiB/)
    assert.match(source, /MiB/)
    assert.match(source, /GiB/)
    assert.match(source, /TiB/)
  }
  assert.match(kg, /getListDetailByGcidChain/)
  assert.match(tx, /name: '推荐'/)
  assert.match(tx, /getRecommendList\(page\)/)
})

const loadPlaybackSource = async(relativePath: string, context: Record<string, unknown>, entry: string) => {
  const source = stripTypeScriptTypes(await readSource(relativePath))
    .replace(/^import [\s\S]*? from '[^']+'\r?\n/gm, '')
    .replace(/^export default /gm, 'const setup = ')
    .replace(/^export /gm, '')
  return runInNewContext(source + '\n' + entry, context)
}

const setupMediaCard = async() => {
  const images: Array<{ onload?: () => void }> = []
  const registrations: Array<() => void> = []
  const commands: Array<string | number> = []
  const actions = new Map<string, ((details?: any) => void) | null>()
  let positionState: MediaPositionState | undefined
  const session = {
    metadata: null as MediaMetadata | null,
    playbackState: 'none',
    setActionHandler: (action: string, handler: ((details?: any) => void) | null) => { actions.set(action, handler) },
    setPositionState: (position?: MediaPositionState) => { positionState = position },
  }
  let onPositionChanged = () => {}
  let dispose = () => {}
  let changeTrackId!: (id: string | null) => void
  const audio = { duration: 120, time: 64, rate: 1 }
  const musicInfo = { id: null as string | null, name: '', singer: '', album: '', pic: '' }
  const isPlay = { value: false }
  const playMusicInfo = { musicInfo: null as { id: string } | null }
  const MediaMetadataMock = class {
    title: string
    artist: string
    album: string
    constructor(metadata: MediaMetadataInit) {
      this.title = metadata.title ?? ''
      this.artist = metadata.artist ?? ''
      this.album = metadata.album ?? ''
      Object.defineProperty(this, 'artwork', {
        value: Object.freeze([...(metadata.artwork ?? [])]),
        writable: false,
      })
    }
  }
  const appEvent = Object.assign(new EventEmitter(), {
    setProgress: (time: number) => {
      commands.push(time)
      audio.time = time
      onPositionChanged()
    },
  })
  const setup = await loadPlaybackSource('../src/renderer/core/useApp/usePlayer/useMediaSessionInfo.ts', {
    Audio: class {
      play = () => new Promise<void>(resolve => { registrations.push(resolve) })
      pause() {}
      removeAttribute() {}
    },
    Image: class {
      onload?: () => void
      constructor() { images.push(this) }
    },
    navigator: { mediaSession: session },
    window: { app_event: appEvent, MediaMetadata: MediaMetadataMock },
    musicInfo, isPlay, playMusicInfo,
    onBeforeUnmount: (callback: () => void) => { dispose = callback },
    watch: (_get: () => string | null, listener: typeof changeTrackId) => { changeTrackId = listener },
    require: () => 'silence.mp3',
    getDuration: () => audio.duration,
    getCurrentTime: () => audio.time,
    getPlaybackRate: () => audio.rate,
    onMediaPositionChanged: (callback: () => void) => {
      onPositionChanged = callback
      return () => { onPositionChanged = () => {} }
    },
    play: () => { commands.push('play') },
    pause: () => { commands.push('pause') },
    playNext: () => { commands.push('next') },
    playPrev: () => { commands.push('previous') },
    stop: () => { appEvent.emit('stop') },
  }, 'setup')
  setup()

  return {
    appEvent, audio, actions, commands, images, registrations, session, isPlay, musicInfo,
    position: () => positionState,
    positionChanged: () => { onPositionChanged() },
    select: (id: string, pic = 'https://example.test/shared.jpg') => {
      playMusicInfo.musicInfo = { id }
      Object.assign(musicInfo, { id, name: 'Track ' + id, singer: 'Artist ' + id, album: 'Album ' + id, pic })
      appEvent.emit('musicToggled')
    },
    clear: () => {
      playMusicInfo.musicInfo = musicInfo.id = null
      changeTrackId(null)
    },
    dispose: () => { dispose() },
  }
}

const flushMediaEvents = () => new Promise(resolve => { setImmediate(resolve) })

void test('system media metadata keeps the current cover across playback and output changes', async() => {
  const card = await setupMediaCard()
  card.select('A')
  card.select('B')
  assert.equal(card.session.metadata?.title, 'Track B')
  assert.equal(card.session.metadata?.artist, 'Artist B')
  assert.equal(card.session.metadata?.album, 'Album B')
  card.images[1].onload!()
  const loaded = card.session.metadata
  card.images[0].onload!()
  assert.equal(card.session.metadata, loaded)
  assert.equal(loaded?.artwork[0].src, card.musicInfo.pic)

  card.appEvent.emit('play')
  card.appEvent.emit('playerOutputChanged')
  assert.equal(card.session.metadata, loaded)
  assert.equal(card.images.length, 2)

  card.select('C', 'https://example.test/missing.jpg')
  card.images[1].onload!()
  assert.equal(card.session.metadata?.title, 'Track C')
  assert.equal(card.session.metadata?.artwork.length, 0)
  card.clear()
  card.images[2].onload!()
  for (const finish of card.registrations) finish()
  await flushMediaEvents()
  assert.equal(card.session.metadata, null)
  assert.equal(card.session.playbackState, 'none')
})

void test('system media progress and controls follow real audio events across track changes', async() => {
  const card = await setupMediaCard()
  const initialPosition = { duration: 0, position: 0, playbackRate: 1 }
  card.select('A')
  card.appEvent.emit('playerLoadeddata')
  card.appEvent.emit('play')
  assert.equal(card.position()?.position, 64)
  card.isPlay.value = true
  card.actions.get('pause')!()
  card.actions.get('nexttrack')!()
  card.actions.get('previoustrack')!()
  card.actions.get('seekto')!({ seekTime: 112 })
  assert.deepEqual(card.commands, ['pause', 'next', 'previous', 112])
  assert.equal(card.position()?.position, 112)

  card.audio.rate = 1.5
  card.positionChanged()
  assert.equal(card.position()?.playbackRate, 1.5)
  card.appEvent.emit('pause')
  assert.equal(card.session.playbackState, 'paused')
  card.isPlay.value = false
  card.actions.get('play')!()
  assert.equal(card.commands.at(-1), 'play')

  card.select('B', '')
  assert.deepEqual({ ...card.position() }, initialPosition)
  assert.equal(card.session.playbackState, 'paused')
  card.musicInfo.pic = 'https://example.test/b.jpg'
  card.appEvent.emit('picUpdated')
  for (const finish of card.registrations) finish()
  card.positionChanged()
  await flushMediaEvents()
  assert.deepEqual({ ...card.position() }, initialPosition)

  card.audio.time = 0
  card.appEvent.emit('playerLoadeddata')
  assert.equal(card.position()?.position, 0)
  card.appEvent.emit('play')
  card.audio.duration = NaN
  card.positionChanged()
  assert.deepEqual({ ...card.position() }, initialPosition)
  card.actions.get('stop')!()
  assert.equal(card.session.playbackState, 'none')
  assert.deepEqual({ ...card.position() }, initialPosition)
  card.appEvent.emit('playerOutputChanged')
  const finish = card.registrations.at(-1)!
  card.dispose()
  finish()
  await flushMediaEvents()
  assert.equal(card.session.metadata, null)
  assert.equal(card.position(), undefined)
  assert.equal(card.actions.get('play'), null)
  assert.equal(card.appEvent.listenerCount('playerOutputChanged'), 0)
})

void test('the media card refreshes after the selected audio output is ready', async() => {
  const outputChanges: string[] = []
  const pendingOutputs: Array<() => void> = []
  let devices = [{ deviceId: 'headphones', label: 'Headphones', kind: 'audiooutput' }]
  const settings = { 'player.mediaDeviceId': 'headphones', 'player.isMediaDeviceRemovedStopPlay': true }
  let deviceChanged!: () => Promise<void>
  let pauseCount = 0
  const setup = await loadPlaybackSource('../src/renderer/core/useApp/usePlayer/useMediaDevice.ts', {
    navigator: {
      mediaDevices: {
        enumerateDevices: async() => devices,
        addEventListener: (_name: string, handler: typeof deviceChanged) => { deviceChanged = handler },
      },
    },
    appSetting: settings,
    isPlay: { value: true },
    setMediaDeviceId: () => new Promise<void>(resolve => { pendingOutputs.push(resolve) }),
    saveMediaDeviceId: (id: string) => { settings['player.mediaDeviceId'] = id },
    pause: () => { pauseCount++ },
    watch: () => {},
    onBeforeUnmount: () => {},
    window: {
      lx: {},
      app_event: {
        playerDeviceChanged: () => {},
        playerOutputChanged: () => { outputChanges.push(settings['player.mediaDeviceId']) },
      },
    },
  }, 'setup')
  setup()
  await flushMediaEvents()
  assert.deepEqual(outputChanges, [])
  pendingOutputs.shift()!()
  await flushMediaEvents()
  assert.deepEqual(outputChanges, ['headphones'])

  devices = [{ deviceId: 'default', label: 'Default speakers', kind: 'audiooutput' }]
  const change = deviceChanged()
  await flushMediaEvents()
  assert.equal(pauseCount, 1)
  assert.deepEqual(outputChanges, ['headphones'])
  pendingOutputs.shift()!()
  await change
  assert.deepEqual(outputChanges, ['headphones', 'default'])
})
const loadKugouSource = (path: string, context: Record<string, unknown>) =>
  loadPlaybackSource(path, context, 'setup')

void test('Kugou keeps grouped tracks and the page number of each playlist fallback', async() => {
  const search = await loadKugouSource('../src/renderer/utils/musicSdk/kg/musicSearch.js', {})
  const primary = { Audioid: '1', FileHash: 'a' }
  const child = { Audioid: '2', FileHash: 'b' }
  search.filterData = (item: typeof primary) => item.Audioid
  assert.deepEqual(Array.from(search.handleResult([{ ...primary, Grp: [primary, child, child] }])), ['1', '2'])

  const playlist = await loadKugouSource('../src/renderer/utils/musicSdk/kg/songList.js', {
    signatureParams: () => 'offline-fixture',
  })
  playlist.getSongListDetailByGlobalSpecialId = async() => { throw new Error('fixture upstream failure') }
  const requests: Array<[number, number]> = []
  playlist.createHttp = async(input: string) => {
    const params = new URL(input).searchParams
    const page = Number(params.get('page'))
    const limit = Number(params.get('pagesize'))
    requests.push([page, limit])
    return { info: [page] }
  }
  assert.deepEqual(Array.from(await playlist.createGetListDetail2Task('test-list', 650)), [1, 2, 3])
  assert.deepEqual(requests, [[1, 300], [2, 300], [3, 300]])
})

void test('delayed collection checks cannot publish an older player status', async() => {
  const appEvent = new EventEmitter()
  const sent: Array<Record<string, unknown>> = []
  const pending = new Map<string, (value: boolean) => void>()
  const musicInfo = { id: 'a', name: 'Track A', singer: 'Artist A', album: 'Album A', pic: null as string | null, lrc: null as string | null, tlrc: null, rlrc: null, lxlrc: null }
  const playMusicInfo = { musicInfo: { id: 'a' } }
  const setup = await loadPlaybackSource('../src/renderer/core/useApp/usePlayer/usePlayStatus.ts', {
    window: { app_event: appEvent },
    sendPlayerStatus: (status: Record<string, unknown>) => sent.push(status),
    onPlayerAction: () => () => {},
    loveList: { id: 'love' },
    checkListExistMusic: (_listId: string, musicId: string) => new Promise<boolean>(resolve => pending.set(musicId, resolve)),
    addListMusics: () => {},
    removeListMusics: () => {},
    playMusicInfo,
    musicInfo,
    throttle: (handler: (...args: unknown[]) => unknown) => handler,
    pause: () => {},
    play: () => {},
    playNext: () => {},
    playPrev: () => {},
    playProgress: { maxPlayTime: 0, nowPlayTime: 0 },
    appSetting: { 'player.playbackRate': 1 },
    lyric: { lines: [] },
    onBeforeUnmount: () => {},
    watch: () => {},
  }, 'setup')
  setup()

  appEvent.emit('musicToggled')
  playMusicInfo.musicInfo = { id: 'b' }
  Object.assign(musicInfo, { id: 'b', name: 'Track B', singer: 'Artist B', album: 'Album B' })
  appEvent.emit('musicToggled')

  pending.get('b')!(true)
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(sent.length, 1)
  assert.equal(sent[0].name, 'Track B')
  assert.equal(sent[0].collect, true)

  pending.get('a')!(false)
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(sent.length, 1)
  assert.equal(sent[0].name, 'Track B')
  assert.equal(sent[0].collect, true)
})

void test('desktop lyrics use the supplied timestamp and discard pending playback on pause or track change', async() => {
  const appEvent = new EventEmitter()
  let time = 28.5
  let nextTimerId = 0
  const timers = new Map<number, () => void>()
  const messages: LX.DesktopLyric.LyricActions[] = []
  const isPlay = { value: true }
  const musicInfo = { id: 'a', lrc: '[00:28.500]line' }
  const port = { postMessage: (message: LX.DesktopLyric.LyricActions) => { messages.push(message) } }
  const main = await loadPlaybackSource('../src/renderer/core/lyric.ts', {
    Lyric: class {
      setLyric() {}
      setOffset() {}
      pause() {}
      play() {}
    },
    setTimeout: (callback: () => void) => { timers.set(++nextTimerId, callback); return nextTimerId },
    clearTimeout: (id: number) => { timers.delete(id) },
    onNewDesktopLyricProcess: (listener: (info: unknown) => void) => listener({ event: { ports: [port] } }),
    getPlayerCurrentTime: () => time,
    appSetting: {},
    lyric: { line: 0, offset: 0 },
    setTempOffset: () => {},
    setText: () => {},
    musicInfo,
    isPlay,
    console: { log: () => {} },
  }, '({ init, play, setLyric, setLyricOffset, pause, stop, sendInfo, setPlaybackRate })')
  const setup = await loadPlaybackSource('../src/renderer/core/useApp/usePlayer/useLyric.ts', {
    ...main,
    window: { app_event: appEvent },
    appSetting: {},
    debounce: (handler: () => void) => handler,
    onBeforeUnmount: () => {},
    watch: () => {},
  }, 'setup')
  setup()
  main.sendInfo()
  const playing = messages.at(-1)!

  const desktopPlayback: Array<number | false> = []
  const desktop = await loadPlaybackSource('../src/renderer-lyric/core/mainWindowChannel.ts', {
    setMusicInfo: () => {},
    setIsPlay: () => {},
    lyrics: {},
    setLyric: () => {},
    play: (position: number) => desktopPlayback.push(position),
    pause: () => desktopPlayback.push(false),
    stop: () => desktopPlayback.push(false),
    setImmediate: (callback: () => void) => callback(),
  }, 'handleDesktopLyricMessage')
  desktop(playing)
  assert.deepEqual(desktopPlayback, [28500])

  appEvent.emit('lyricUpdated')
  main.setLyricOffset(20)
  assert.equal(timers.size, 1)
  appEvent.emit('pause')
  assert.equal(timers.size, 0)

  appEvent.emit('lyricUpdated')
  assert.equal(timers.size, 1)
  musicInfo.id = 'b'
  appEvent.emit('musicToggled')
  assert.equal(timers.size, 0)
  const stopped = messages.at(-1)!
  assert.equal(stopped.action, 'set_info')
  assert.equal(stopped.data.id, 'b')
  assert.equal(stopped.data.played_time, 0)
  desktop(stopped)
  assert.deepEqual(desktopPlayback, [28500, false])

  appEvent.emit('lyricUpdated')
  time = 0.25
  const resume = Array.from(timers.values())[0]
  resume()
  desktop(messages.at(-1)!)
  assert.deepEqual(desktopPlayback, [28500, false, 250])
})

void test('one-line and two-line lyrics wait for the actual line time and retain source millisecond semantics', async() => {
  let now = 0
  let timer: { callback: () => void, at: number } | undefined
  const LinePlayer = await loadPlaybackSource('../src/common/utils/lyric-font-player/line-player.js', {
    getNow: () => now,
    TimeoutTools: class {
      start(callback: () => void, delay: number) { timer = { callback, at: now + delay } }
      clear() { timer = undefined }
    },
  }, 'setup')
  const output: string[] = []
  const player = new LinePlayer({ onPlay: (_line: number, text: string) => output.push(text) })
  const advance = (expectedTime: number) => {
    const pending = timer
    assert.equal(pending?.at, expectedTime)
    assert.ok(pending)
    now = pending.at
    timer = undefined
    pending.callback()
  }

  player.setLyric('[00:01.5]first\n[00:03.05]last', ['[00:01.5]translation'])
  assert.equal(player.lines[0].time, 1050)
  assert.equal(player.lines[0].extendedLyrics[0], 'translation')
  player.play(0)
  assert.deepEqual(output, [''])
  advance(1050)
  assert.deepEqual(output, ['', 'first'])
  advance(3050)
  assert.deepEqual(output, ['', 'first', 'last'])
  assert.equal(timer, undefined)

  now = 0
  player.setLyric('[00:01.005]precise\n[00:03.050]last')
  assert.equal(player.lines[0].time, 1005)
  player.play(0)
  assert.equal(output.at(-1), '')
  advance(1005)
  assert.equal(output.at(-1), 'precise')
  advance(3050)
  assert.equal(output.at(-1), 'last')

  now = 0
  player.setLyric('[00:02.7]single')
  player.play(0)
  assert.equal(output.at(-1), '')
  advance(2070)
  assert.equal(output.at(-1), 'single')
  assert.equal(timer, undefined)
})
