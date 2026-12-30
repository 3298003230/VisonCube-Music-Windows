import getStore from '@main/utils/store'
import { DATA_KEYS, STORE_NAMES } from '@common/constants'
import crypto from 'node:crypto'
import fs from 'node:fs'
import path from 'node:path'
import { getManagedSourceEntries, getManagedUserApiId, isManagedUserApiId, MANAGED_USER_API_ID, type ManagedSourceManifest, type ManagedSourceBundleManifest } from '@common/musicSource'
import { getUserApis, removeManagedApis, upsertManagedApis } from './utils'

export interface ManagedSourceScript {
  source_id: string
  script: string
}

type CachedManifest = ManagedSourceManifest & { user_id?: number }
type CachedBundleManifest = ManagedSourceBundleManifest & { user_id?: number }

const getCacheDir = () => path.join(global.lxDataPath, 'managed-source')
const getManifestPath = () => path.join(getCacheDir(), 'manifest.json')
const getSourcePath = () => path.join(getCacheDir(), 'source.js')
const getTempPath = () => path.join(getCacheDir(), 'source.tmp')
const getManifestTempPath = () => path.join(getCacheDir(), 'manifest.tmp')
const getBundlePath = () => path.join(getCacheDir(), 'bundle.json')
const getSourcesDir = () => path.join(getCacheDir(), 'sources')
const getSourceDir = (entry: ManagedSourceManifest, index: number) => path.join(getSourcesDir(), getManagedUserApiId(entry.source_id, entry.order ?? index + 1))

const hash = (content: string) => crypto.createHash('sha256').update(content, 'utf8').digest('hex').toUpperCase()
const isScript = (script: string) => /^\/\*[\S|\s]+?\*\//.test(script)

const replaceFile = async(fromPath: string, toPath: string) => {
  await fs.promises.rm(toPath, { force: true })
  await fs.promises.rename(fromPath, toPath)
}

const getScripts = (manifest: ManagedSourceBundleManifest, script: string | undefined, scripts: ManagedSourceScript[] | undefined) => {
  const entries = getManagedSourceEntries(manifest)
  if (scripts?.length) {
    const scriptMap = new Map(scripts.map(item => [item.source_id, item.script]))
    if (scripts.length !== entries.length || scriptMap.size !== entries.length) throw new Error('音源脚本与清单不一致')
    return entries.map(entry => {
      const content = scriptMap.get(entry.source_id)
      if (content == null) throw new Error(`音源「${entry.name}」下载内容缺失`)
      return { entry, script: content }
    })
  }
  if (entries.length !== 1 || !script) throw new Error('音源脚本与清单不一致')
  return [{ entry: entries[0], script }]
}

const writeBundleCache = async(userId: number, manifest: ManagedSourceBundleManifest, scripts: Array<{ entry: ManagedSourceManifest, script: string }>, assertCurrent: () => void = () => {}) => {
  const cacheDir = getCacheDir()
  const stagingDir = path.join(cacheDir, `staging-${Date.now()}-${Math.random().toString(16).slice(2)}`)
  const stagingSourcesDir = path.join(stagingDir, 'sources')
  const previousSourcesDir = `${getSourcesDir()}.previous`
  const previousBundlePath = `${getBundlePath()}.previous`
  let previousSourcesMoved = false
  let previousBundleMoved = false
  await fs.promises.mkdir(stagingSourcesDir, { recursive: true })
  try {
    for (const { entry, script } of scripts) {
      const scriptSize = Buffer.byteLength(script, 'utf8')
      if (!isScript(script)) throw new Error(`音源「${entry.name}」文件格式无效`)
      if (scriptSize > entry.max_size) throw new Error(`音源「${entry.name}」超过大小限制`)
      if (hash(script) !== entry.sha256.toUpperCase()) throw new Error(`音源「${entry.name}」校验失败`)
      const entryDir = path.join(stagingSourcesDir, getManagedUserApiId(entry.source_id, entry.order))
      await fs.promises.mkdir(entryDir, { recursive: true })
      await fs.promises.writeFile(path.join(entryDir, 'source.js'), script, 'utf8')
      await fs.promises.writeFile(path.join(entryDir, 'manifest.json'), JSON.stringify({ ...entry, user_id: userId }), 'utf8')
    }
    await fs.promises.writeFile(path.join(stagingDir, 'bundle.json'), JSON.stringify({ ...manifest, sources: scripts.map(item => item.entry), user_id: userId }), 'utf8')
    assertCurrent()
    await fs.promises.rm(previousSourcesDir, { recursive: true, force: true })
    const currentSourcesDir = getSourcesDir()
    if (await fs.promises.stat(currentSourcesDir).catch(() => null)) {
      await fs.promises.rename(currentSourcesDir, previousSourcesDir)
      previousSourcesMoved = true
    }
    await fs.promises.rename(stagingSourcesDir, currentSourcesDir)
    await fs.promises.rm(previousBundlePath, { force: true })
    if (await fs.promises.stat(getBundlePath()).catch(() => null)) {
      await fs.promises.rename(getBundlePath(), previousBundlePath)
      previousBundleMoved = true
    }
    await fs.promises.rename(path.join(stagingDir, 'bundle.json'), getBundlePath())
    await fs.promises.rm(previousBundlePath, { force: true })
    await fs.promises.rm(previousSourcesDir, { recursive: true, force: true })
    await fs.promises.rm(getManifestPath(), { force: true })
    await fs.promises.rm(getSourcePath(), { force: true })
    await fs.promises.rm(getTempPath(), { force: true })
    await fs.promises.rm(getManifestTempPath(), { force: true })
  } catch (error) {
    await fs.promises.rm(stagingDir, { recursive: true, force: true })
    if (previousSourcesMoved && !await fs.promises.stat(getSourcesDir()).catch(() => null)) {
      await fs.promises.rename(previousSourcesDir, getSourcesDir()).catch(() => {})
    }
    if (previousBundleMoved && !await fs.promises.stat(getBundlePath()).catch(() => null)) {
      await fs.promises.rename(previousBundlePath, getBundlePath()).catch(() => {})
    }
    throw error
  }
  await fs.promises.rm(stagingDir, { recursive: true, force: true })
}

const readCachedBundle = async(userId: number) => {
  const manifest = JSON.parse(await fs.promises.readFile(getBundlePath(), 'utf8')) as CachedBundleManifest
  if (manifest.user_id !== userId) throw new Error('managed source belongs to another user')
  const entries = getManagedSourceEntries(manifest)
  const scripts = [] as Array<{ entry: ManagedSourceManifest, script: string }>
  for (let index = 0; index < entries.length; index++) {
    const entry = entries[index]
    const entryDir = getSourceDir(entry, index)
    const cachedManifest = JSON.parse(await fs.promises.readFile(path.join(entryDir, 'manifest.json'), 'utf8')) as CachedManifest
    const script = await fs.promises.readFile(path.join(entryDir, 'source.js'), 'utf8')
    if (cachedManifest.user_id !== userId || cachedManifest.sha256.toUpperCase() !== entry.sha256.toUpperCase() || !isScript(script) || hash(script) !== entry.sha256.toUpperCase()) throw new Error('cached source checksum mismatch')
    scripts.push({ entry, script })
  }
  return { manifest, scripts }
}

const readLegacySource = async(userId: number) => {
  const manifest = JSON.parse(await fs.promises.readFile(getManifestPath(), 'utf8')) as CachedManifest
  if (manifest.user_id !== userId) throw new Error('managed source belongs to another user')
  getManagedSourceEntries(manifest)
  const script = await fs.promises.readFile(getSourcePath(), 'utf8')
  if (!isScript(script) || hash(script) !== manifest.sha256.toUpperCase()) throw new Error('cached source checksum mismatch')
  return { manifest, scripts: [{ entry: { ...manifest, order: 1 }, script }] }
}

export const installManagedSource = async(params: { userId: number, sessionToken?: string, manifest: ManagedSourceBundleManifest, script?: string, scripts?: ManagedSourceScript[] }) => {
  const { userId, manifest } = params
  const assertCurrent = () => {
    if (!params.sessionToken) return
    const session = getStore(STORE_NAMES.DATA).get<{ user: { id: number }, token: string }>(DATA_KEYS.authSession)
    if (session?.user?.id !== userId || session?.token !== params.sessionToken) throw new Error('登录状态已变化，请重新更新音源')
  }
  assertCurrent()
  const scripts = getScripts(manifest, params.script, params.scripts)
  for (const item of scripts) {
    if (item.entry.source_mode === 'link') item.entry = { ...item.entry, sha256: hash(item.script) }
  }
  await fs.promises.mkdir(getCacheDir(), { recursive: true })
  await writeBundleCache(userId, manifest, scripts, assertCurrent)
  assertCurrent()
  await upsertManagedApis(scripts.map(({ entry, script }) => ({
    id: getManagedUserApiId(entry.source_id, entry.order),
    script,
    manifest: entry,
  })))
  return getUserApis()
}

export const clearManagedSourceCache = async(ids?: string[]) => {
  if (!ids?.length) {
    await fs.promises.rm(getCacheDir(), { recursive: true, force: true })
    return
  }
  try {
    const manifest = JSON.parse(await fs.promises.readFile(getBundlePath(), 'utf8')) as CachedBundleManifest
    const entries = getManagedSourceEntries(manifest)
    const removed = new Set(ids.filter(isManagedUserApiId))
    const remaining = entries.filter((entry, index) => !removed.has(getManagedUserApiId(entry.source_id, entry.order ?? index + 1)))
    if (!remaining.length) {
      await fs.promises.rm(getCacheDir(), { recursive: true, force: true })
      return
    }
    for (let index = 0; index < entries.length; index++) {
      const entry = entries[index]
      if (!remaining.includes(entry)) await fs.promises.rm(getSourceDir(entry, index), { recursive: true, force: true })
    }
    const first = remaining[0]
    await fs.promises.writeFile(getManifestTempPath(), JSON.stringify({ ...first, sources: remaining, user_id: manifest.user_id }), 'utf8')
    await replaceFile(getManifestTempPath(), getBundlePath())
  } catch {
    await fs.promises.rm(getCacheDir(), { recursive: true, force: true })
  }
}

export const hydrateManagedSource = async(userId: number) => {
  try {
    const cached = await fs.promises.stat(getBundlePath()).then(async() => readCachedBundle(userId)).catch(async() => readLegacySource(userId))
    await upsertManagedApis(cached.scripts.map(({ entry, script }) => ({
      id: getManagedUserApiId(entry.source_id, entry.order),
      script,
      manifest: entry,
    })))
    return true
  } catch {
    removeManagedApis()
    return false
  }
}

export { MANAGED_USER_API_ID }
