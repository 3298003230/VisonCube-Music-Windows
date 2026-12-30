import { ref } from '@common/utils/vueTools'
import { AUTH_REQUEST_TIMEOUT_MS, AUTH_SERVER_URL } from '@renderer/features/auth/config'
import { authSession } from '@renderer/features/auth/state'
import { userApi } from '@renderer/store'
import { installManagedSource as installManagedSourceRemote, hydrateManagedSource as hydrateManagedSourceRemote } from '@renderer/utils/ipc'
import { getManagedSourceEntries, MANAGED_USER_API_ID, type ManagedSourceBundleManifest } from '@common/musicSource'

interface MusicSourceScript {
  source_id: string
  script: string
}

export type ManagedSourcePhase = 'idle' | 'updating' | 'ready' | 'error'
export const managedSourceStatus = ref<{ phase: ManagedSourcePhase, manifest?: ManagedSourceBundleManifest, message?: string }>({ phase: 'idle' })

const request = async(url: string, token: string, accept: string, direct = false) => {
  if (!direct && !url.startsWith(`${AUTH_SERVER_URL}/api/`)) throw new Error('音源认证地址无效')
  const controller = new AbortController()
  const timeoutId = window.setTimeout(() => { controller.abort() }, AUTH_REQUEST_TIMEOUT_MS)
  try {
    const response = await fetch(url, {
      headers: direct ? { Accept: accept } : { Accept: accept, Authorization: `Bearer ${token}` },
      credentials: 'omit',
      redirect: direct ? 'follow' : 'error',
      signal: controller.signal,
    })
    if (!response.ok) {
      let message = `音源请求失败（${response.status}）`
      try {
        const body = await response.json() as { detail?: string }
        if (!direct && body.detail) message = body.detail
      } catch {
        // Keep the HTTP status when the server does not return JSON.
      }
      throw Object.assign(new Error(message), { status: response.status })
    }
    return response
  } finally {
    window.clearTimeout(timeoutId)
  }
}

export const hydrateManagedSource = async() => {
  const session = authSession.value
  if (!session) return false
  return hydrateManagedSourceRemote(session.user.id)
}

let updateGeneration = 0

export const updateManagedSource = async() => {
  const session = authSession.value
  if (!session) throw new Error('请先登录账号')
  const current = ++updateGeneration
  const isCurrentSession = () => current === updateGeneration && authSession.value?.user.id === session.user.id && authSession.value?.token === session.token
  managedSourceStatus.value = { phase: 'updating' }
  try {
    let manifestResponse = await request(`${AUTH_SERVER_URL}/api/v2/music-sources`, session.token, 'application/json').catch(async(error) => {
      if ((error as { status?: number }).status === 404) return request(`${AUTH_SERVER_URL}/api/music-sources`, session.token, 'application/json')
      throw error
    })
    const manifest = await manifestResponse.json() as ManagedSourceBundleManifest
    const entries = getManagedSourceEntries(manifest)
    const scripts: MusicSourceScript[] = []
    for (const entry of entries) {
      const contentResponse = await request(entry.content_url, session.token, 'application/javascript', entry.source_mode === 'link')
      scripts.push({ source_id: entry.source_id, script: await contentResponse.text() })
    }
    if (!isCurrentSession()) throw new Error('登录状态已变化，请重新更新音源')
    const list = await installManagedSourceRemote({ userId: session.user.id, sessionToken: session.token, manifest, script: scripts.length == 1 ? scripts[0].script : undefined, scripts: scripts.length > 1 ? scripts : undefined }) as LX.UserApi.UserApiInfo[]
    if (!isCurrentSession()) throw new Error('登录状态已变化，请重新更新音源')
    userApi.list = list
    return manifest
  } catch (error) {
    const message = error instanceof Error ? error.message : '音源更新失败'
    if (isCurrentSession()) managedSourceStatus.value = { phase: 'error', message }
    throw error
  }
}

export { MANAGED_USER_API_ID }
