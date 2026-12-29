'use client'

import { useCallback, useEffect, useRef, useState } from 'react'
import { type Game, type Me, errorCode, getGame, getMe } from '@/utils/api'

const REFRESH_MS = 2_000

/**
 * Polls a game, by id or by contract address, and reads who the player is.
 * The last game read stays available while the server is unreachable.
 */
export function useGame(ref: string) {
  const [game, setGame] = useState<Game | null>(null)
  const [me, setMe] = useState<Me | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [meError, setMeError] = useState<string | null>(null)
  const started = useRef(0)
  const applied = useRef(0)

  const refresh = useCallback(async () => {
    const request = ++started.current
    let next: Game | null = null
    let code: string | null = null
    try {
      next = await getGame(ref)
    } catch (error) {
      code = errorCode(error)
    }

    // A slow answer must not replace a more recent one
    if (request < applied.current) return
    applied.current = request
    if (next) setGame(next)
    setError(code)
  }, [ref])

  useEffect(() => {
    let cancelled = false
    let timer: ReturnType<typeof setTimeout>

    const poll = async () => {
      await refresh()
      if (!cancelled) timer = setTimeout(poll, REFRESH_MS)
    }
    poll()

    return () => {
      cancelled = true
      clearTimeout(timer)
    }
  }, [refresh])

  useEffect(() => {
    let cancelled = false
    let timer: ReturnType<typeof setTimeout>

    const load = async () => {
      try {
        const next = await getMe()
        if (cancelled) return
        setMe(next)
        setMeError(null)
      } catch (error) {
        if (cancelled) return
        setMeError(errorCode(error))
        timer = setTimeout(load, REFRESH_MS)
      }
    }
    load()

    return () => {
      cancelled = true
      clearTimeout(timer)
    }
  }, [])

  return { game, me, error: error ?? meError, refresh }
}
