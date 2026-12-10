import { onBeforeUnmount, watch } from '@common/utils/vueTools'
import { getCurrentTime, getDuration, getPlaybackRate, onMediaPositionChanged } from '@renderer/plugins/player'
import { isPlay, musicInfo, playMusicInfo } from '@renderer/store/player/state'
import { pause, play, playNext, playPrev, stop } from '@renderer/core/player'

// Chromium can clear the Windows media card when the position state is unset.
const initialPosition = { duration: 0, position: 0, playbackRate: 1 }

export default () => {
  const session = navigator.mediaSession
  // The silent audio keeps the system controls registered. Only the real player updates playback state.
  const emptyAudio = new Audio()
  emptyAudio.autoplay = false
  emptyAudio.src = require('@renderer/assets/medias/Silence02s.mp3')
  emptyAudio.controls = false
  emptyAudio.preload = 'auto'
  emptyAudio.onplaying = () => { emptyAudio.pause() }

  let track: { id: string, pic: string | null, metadata: MediaMetadata } | null = null
  let registration = 0
  let audioReady = false

  const updateMetadata = () => {
    const { id, pic, name: title, singer: artist, album } = musicInfo
    if (id == null) {
      track = null
      session.metadata = null
      return
    }

    if (track?.id === id && track.pic === pic) {
      const metadata = track.metadata
      if (metadata.title !== title || metadata.artist !== artist || metadata.album !== album) {
        track.metadata = new window.MediaMetadata({ title, artist, album, artwork: [...metadata.artwork] })
      }
      session.metadata = track.metadata
      return
    }

    const current = { id, pic, metadata: new window.MediaMetadata({ title, artist, album }) }
    track = current
    session.metadata = current.metadata
    if (!pic) return

    const image = new Image()
    image.onload = () => {
      if (track !== current || musicInfo.id !== id || musicInfo.pic !== pic) return
      const { title, artist, album } = current.metadata
      current.metadata = new window.MediaMetadata({ title, artist, album, artwork: [{ src: pic }] })
      session.metadata = current.metadata
    }
    image.src = pic
  }

  const updatePositionState = () => {
    if (!audioReady) return

    const duration = getDuration()
    const position = getCurrentTime()
    const playbackRate = getPlaybackRate()
    if (!Number.isFinite(duration) || duration <= 0 || !Number.isFinite(position) ||
        !Number.isFinite(playbackRate) || playbackRate === 0) {
      session.setPositionState(initialPosition)
      return
    }
    session.setPositionState({
      duration,
      position: Math.min(duration, Math.max(0, position)),
      playbackRate,
    })
  }

  const resetPositionState = () => {
    audioReady = false
    session.setPositionState(initialPosition)
  }

  const keepMediaSession = () => {
    const attempt = ++registration
    void emptyAudio.play().catch(() => {}).then(() => {
      if (attempt !== registration || track?.id !== musicInfo.id) return
      updateMetadata()
      updatePositionState()
    })
  }

  const handleTrackChange = () => {
    resetPositionState()
    updateMetadata()
    session.playbackState = track ? 'paused' : 'none'
    if (track) keepMediaSession()
  }

  const handleLoading = () => {
    resetPositionState()
    if (session.playbackState === 'playing') session.playbackState = 'paused'
  }

  const handleEmptied = () => {
    handleLoading()
    if (track) keepMediaSession()
  }

  const handleLoaded = () => {
    audioReady = musicInfo.id != null
    updatePositionState()
  }

  const handlePlay = () => {
    if (musicInfo.id == null) return
    updateMetadata()
    session.playbackState = 'playing'
    handleLoaded()
  }

  const handlePause = () => {
    session.playbackState = musicInfo.id == null ? 'none' : 'paused'
    updatePositionState()
  }

  const handleStop = () => {
    session.playbackState = 'none'
    resetPositionState()
  }

  const handleDeviceChanged = () => {
    if (!track) return
    updateMetadata()
    updatePositionState()
    keepMediaSession()
  }

  const seek = (time: number) => {
    if (!audioReady || !Number.isFinite(time)) return
    const duration = getDuration()
    if (!Number.isFinite(duration) || duration <= 0) return
    window.app_event.setProgress(Math.min(duration, Math.max(0, time)))
  }

  const actions: Array<[MediaSessionAction, MediaSessionActionHandler]> = [
    ['play', () => { if (!isPlay.value && playMusicInfo.musicInfo) play() }],
    ['pause', () => { if (isPlay.value && playMusicInfo.musicInfo) pause() }],
    ['stop', stop],
    ['seekbackward', ({ seekOffset }) => { seek(getCurrentTime() - (seekOffset ?? 5)) }],
    ['seekforward', ({ seekOffset }) => { seek(getCurrentTime() + (seekOffset ?? 5)) }],
    ['seekto', ({ seekTime }) => { if (seekTime != null) seek(seekTime) }],
    ['previoustrack', () => { void playPrev() }],
    ['nexttrack', () => { void playNext() }],
  ]

  const listeners = [
    ['playerLoadstart', handleLoading],
    ['playerLoadeddata', handleLoaded],
    ['playerEmptied', handleEmptied],
    ['playerEnded', handlePause],
    ['play', handlePlay],
    ['pause', handlePause],
    ['stop', handleStop],
    ['error', handlePause],
    ['musicToggled', handleTrackChange],
    ['picUpdated', updateMetadata],
    ['playerOutputChanged', handleDeviceChanged],
  ] as const

  for (const [action, handler] of actions) session.setActionHandler(action, handler)
  for (const [event, handler] of listeners) window.app_event.on(event, handler)
  const removePositionListener = onMediaPositionChanged(updatePositionState)
  watch(() => musicInfo.id, id => {
    if (id == null) handleTrackChange()
  })
  handleTrackChange()

  onBeforeUnmount(() => {
    registration++
    track = null
    emptyAudio.onplaying = null
    emptyAudio.pause()
    emptyAudio.removeAttribute('src')
    removePositionListener()
    for (const [event, handler] of listeners) window.app_event.off(event, handler)
    for (const [action] of actions) session.setActionHandler(action, null)
    session.metadata = null
    session.playbackState = 'none'
    session.setPositionState()
  })
}
