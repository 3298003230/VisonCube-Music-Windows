import { computed, ref } from '@common/utils/vueTools'
import { isSessionUsable } from '@common/utils/authSession'
import * as authApi from './api'
import type { AuthSession, AuthUser, PasswordCredentials, RegisterCredentials } from './models'
import { clearSession, loadSession, saveSession } from './storage'
import { stopMusicCloudSync, updateMusicCloudSyncSession } from '@renderer/features/musicSync'

export const authSession = ref<AuthSession | null>(null)
export const authReady = ref(false)
export const authUser = computed<AuthUser | null>(() => authSession.value?.user ?? null)

let sessionGeneration = 0

const assertCurrentSession = (generation: number) => {
  if (generation !== sessionGeneration) throw new authApi.AuthApiError(409, '登录会话已变化，请重试')
}

const persistSession = (session: AuthSession, generation: number) => {
  assertCurrentSession(generation)
  sessionGeneration++
  authSession.value = session
  saveSession(session)
  updateMusicCloudSyncSession(session)
  return session
}

export const restoreSession = async() => {
  performance.mark('startup:session-restore:start')
  const generation = sessionGeneration
  try {
    const session = await loadSession()
    if (generation !== sessionGeneration) return
    if (session && isSessionUsable(session)) {
      authSession.value = session
    } else if (session) {
      clearSession()
    }
  } catch {
    if (generation === sessionGeneration) clearSession()
  } finally {
    authReady.value = true
    performance.mark('startup:session-restore:end')
  }
}

export const login = async(credentials: PasswordCredentials) => {
  const generation = ++sessionGeneration
  return persistSession(await authApi.login(credentials), generation)
}

export const register = async(credentials: RegisterCredentials) => {
  const generation = ++sessionGeneration
  return persistSession(await authApi.register(credentials), generation)
}

const requireSession = () => {
  const session = authSession.value
  if (!session || !isSessionUsable(session)) throw new authApi.AuthApiError(401, '登录状态已失效，请重新登录')
  return session
}

export const refreshUser = async() => {
  const session = requireSession()
  const generation = sessionGeneration
  const user = await authApi.me(session.token)
  assertCurrentSession(generation)
  authSession.value = { ...session, user }
  saveSession(authSession.value)
  return user
}

export const changePassword = async(oldPassword: string, newPassword: string) => {
  const session = requireSession()
  const generation = sessionGeneration
  return persistSession(await authApi.changePassword(session.token, oldPassword, newPassword), generation)
}

export const signOut = async() => {
  sessionGeneration++
  const session = authSession.value
  authSession.value = null
  stopMusicCloudSync()
  clearSession()
  if (!session || !isSessionUsable(session)) return
  try {
    await authApi.logout(session.token)
  } catch {
    // 本地会话已清除，服务端撤销失败不应阻止用户退出当前设备。
  }
}
