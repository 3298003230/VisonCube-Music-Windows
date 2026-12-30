export const MANAGED_USER_API_ID = 'user_api_managed'
export const MUSIC_SOURCE_MAX_SIZE = 2 * 1024 * 1024

const sanitizeManagedSourceId = (sourceId: string) => sourceId.replace(/[^a-zA-Z0-9_-]/g, '_')

export const getManagedUserApiId = (sourceId: string, order: number = 1) => {
  if (order <= 1) return MANAGED_USER_API_ID
  return `${MANAGED_USER_API_ID}_${sanitizeManagedSourceId(sourceId)}`
}

export const isManagedUserApiId = (id: string) => id === MANAGED_USER_API_ID || id.startsWith(`${MANAGED_USER_API_ID}_`)

export interface ManagedSourceManifest {
  source_mode?: 'link' | 'upload' | 'import'
  schema_version: number
  source_id: string
  name: string
  version: string
  revision: number
  content_url: string
  sha256: string
  max_size: number
  updated_at: string
  order?: number
}

export interface ManagedSourceBundleManifest extends ManagedSourceManifest {
  sources?: ManagedSourceManifest[]
}

export const getManagedSourceEntries = (manifest: ManagedSourceBundleManifest) => {
  if (manifest.schema_version !== 1) throw new Error('服务器返回的音源清单无效')
  const sources = manifest.sources ?? [manifest]
  if (!Array.isArray(sources) || !sources.length) throw new Error('音源清单至少需要一个源')
  const sourceIds = new Set<string>()
  const apiIds = new Set<string>()
  const orders = new Set<number>()
  const entries = sources.map((entry: ManagedSourceManifest, index) => {
    if (entry.schema_version !== 1 || !entry.source_id || !entry.name || !entry.version || (entry.source_mode !== 'link' && !entry.sha256)) {
      throw new Error('服务器返回的音源清单无效')
    }
    const order = entry.order ?? index + 1
    if (!Number.isSafeInteger(entry.revision) || entry.revision < 0) throw new Error('音源版本号无效')
    if (!Number.isSafeInteger(order) || order < 1) throw new Error('音源排序无效')
    if (!Number.isInteger(entry.max_size) || entry.max_size <= 0 || entry.max_size > MUSIC_SOURCE_MAX_SIZE) throw new Error('音源大小限制无效')
    if (entry.source_mode !== 'link' && !/^[a-f\d]{64}$/i.test(entry.sha256)) throw new Error('音源校验值无效')
    let url: URL
    try {
      url = new URL(entry.content_url)
    } catch {
      throw new Error('音源地址无效')
    }
    if (url.protocol !== 'https:' && !(entry.source_mode === 'link' && url.protocol === 'http:')) throw new Error('音源地址必须使用 HTTPS')
    const sourceId = entry.source_id.toLowerCase()
    const apiId = getManagedUserApiId(entry.source_id, order).toLowerCase()
    if (sourceIds.has(sourceId) || apiIds.has(apiId)) throw new Error('音源清单包含重复的源 ID')
    if (orders.has(order)) throw new Error('音源清单包含重复的排序')
    sourceIds.add(sourceId)
    apiIds.add(apiId)
    orders.add(order)
    return { ...entry, order }
  })
  return entries.sort((a, b) => a.order - b.order)
}
