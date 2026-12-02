import { createContext, useContext, useState, useEffect, useRef, useCallback } from 'react'
import { Update, check } from '@tauri-apps/plugin-updater'
import { invoke } from '@tauri-apps/api/core'
import { getCurrentWindow } from '@tauri-apps/api/window'
import { getSetting } from '../lib/settings'

const UpdateContext = createContext()

export function UpdateProvider({ children }) {
  const [updateState, setUpdateState] = useState({ status: 'idle', manifest: null, error: null })
  const checkedRef = useRef(false)
  const latestUpdateRef = useRef(null)
  const [platformInfo, setPlatformInfo] = useState(null)
  const [platformLoaded, setPlatformLoaded] = useState(false)

  useEffect(() => {
    invoke('get_platform_info')
      .then(setPlatformInfo)
      .catch(() => {})
      .finally(() => setPlatformLoaded(true))
  }, [])

  const checkForUpdates = useCallback(async () => {
    if (platformInfo?.self_update_disabled) {
      setUpdateState({ status: 'disabled', manifest: null, error: null })
      return
    }
    setUpdateState({ status: 'checking', manifest: null, error: null })
    try {
      const result = await check()
      if (result) {
        latestUpdateRef.current = result
        const raw = result.rawJson || {}
        const platforms = raw.platforms || {}
        const linuxUrl = platforms['linux-x86_64']?.url || null
        setUpdateState({
          status: 'available',
          manifest: {
            version: result.version,
            body: result.body,
            date: result.date,
            currentVersion: result.currentVersion,
            rawJson: raw,
            downloadUrl: linuxUrl,
          },
          error: null
        })
      } else {
        latestUpdateRef.current = null
        setUpdateState({ status: 'up-to-date', manifest: null, error: null })
      }
    } catch (err) {
      setUpdateState({ status: 'error', manifest: null, error: err?.message ?? String(err) })
    }
  }, [platformInfo])

  const installLatestUpdate = useCallback(async () => {
    if (platformInfo?.self_update_disabled) {
      setUpdateState({ status: 'disabled', manifest: null, error: null })
      return
    }
    if (!latestUpdateRef.current) {
      setUpdateState({ status: 'error', manifest: null, error: 'No update available to install' })
      return
    }

    const url = updateState.manifest?.downloadUrl
    if (!url) {
      setUpdateState({ status: 'error', manifest: null, error: 'No download URL available' })
      return
    }

    setUpdateState(prev => ({ ...prev, status: 'installing' }))

    if (platformInfo?.is_appimage) {
      try {
        await invoke('download_appimage_update', { url })
        const win = getCurrentWindow()
        await win.close()
      } catch (err) {
        setUpdateState({ status: 'error', manifest: null, error: err?.message ?? String(err) })
      }
    } else {
      try {
        await latestUpdateRef.current.downloadAndInstall()
      } catch (err) {
        setUpdateState({ status: 'error', manifest: null, error: err?.message ?? String(err) })
      }
    }
  }, [platformInfo, updateState.manifest?.downloadUrl])

  useEffect(() => {
    if (!platformLoaded || checkedRef.current) return
    checkedRef.current = true
    if (platformInfo?.self_update_disabled) {
      setUpdateState({ status: 'disabled', manifest: null, error: null })
      return
    }
    const autoCheck = getSetting('update_on_startup', true)
    if (autoCheck) {
      checkForUpdates()
    }
  }, [platformLoaded, platformInfo, checkForUpdates])

  return (
    <UpdateContext.Provider value={{
      updateState,
      checkForUpdates,
      installLatestUpdate,
      platformInfo,
      selfUpdateDisabled: platformInfo?.self_update_disabled ?? false,
    }}>
      {children}
    </UpdateContext.Provider>
  )
}

export function useUpdate() {
  const context = useContext(UpdateContext)
  if (!context) {
    throw new Error('useUpdate must be used within UpdateProvider')
  }
  return context
}
