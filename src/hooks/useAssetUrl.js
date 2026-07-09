import { useState, useEffect } from 'react'
import { invoke } from '@tauri-apps/api/core'

export function useAssetUrls(paths, baseDir) {
  const [cache, setCache] = useState({})

  useEffect(() => {
    if (!paths.length || !baseDir) return
    Promise.all(paths.map(async (file) => {
      try {
        const bytes = await invoke('read_file_bytes', {
          relative: `${baseDir}/${file}`
        })
        const blob = new Blob([new Uint8Array(bytes)])
        const url = await new Promise(r => {
          const f = new FileReader()
          f.onload = () => r(f.result)
          f.readAsDataURL(blob)
        })
        return [file, url]
      } catch { return [file, null] }
    })).then(entries => {
      const map = {}
      for (const [k, v] of entries) if (v) map[k] = v
      setCache(map)
    })
  }, [paths.join(','), baseDir])

  return (file) => cache[file] || null
}

export async function readFileAsDataUrl(baseDir, file) {
  try {
    const bytes = await invoke('read_file_bytes', { relative: `${baseDir}/${file}` })
    const blob = new Blob([new Uint8Array(bytes)])
    return await new Promise((resolve, reject) => {
      const f = new FileReader()
      f.onload = () => resolve(f.result)
      f.onerror = reject
      f.readAsDataURL(blob)
    })
  } catch {
    return null
  }
}
