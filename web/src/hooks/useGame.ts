'use client'

import { useCallback, useEffect, useRef, useState } from 'react'
import { type Game, type Me, type Scoring } from '@/utils/api'
import { errorCode, getGame, getMe, getScoring } from '@/utils/api'

const REFRESH_MS = 2_000

/**
 * Polls a game, by id or by contract address, and reads who the player is.
 * The proposed score comes with the game while there is one.
 * The last game read stays available while the server is unreachable.
 */
export function useGame(ref: string) {
  const [game, setGame] = useState<Game | null>(null)
  const [scoring, setScoring] = useState<Scoring | null>(null)
  const [me, setMe] = useState<Me | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [meError, setMeError] = useState<string | null>(null)
  const started = useRef(0)
  const applied = useRef(0)

  const refresh = useCallback(async () => {
    const request = ++started.current
    let next: Game | null = null
    let nextScoring: Scoring | null = null
    let code: string | null = null
    try {
      next = await getGame(ref)
      if (next.state?.phase === 'scoring') nextScoring = await getScoring(ref)
    } catch (error) {
      code = errorCode(error)
      // The opponent answered the proposal between the two reads: the next one shows it
      if (code === 'NotInScoringPhase') return
    }

    // A slow answer must not replace a more recent one
    if (request < applied.current) return
    applied.current = request
    if (next) setGame(next)
    // There is only one proposal per game, so the last one read is still right after an error
    if (!code) setScoring(nextScoring)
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

  return { game, scoring, me, error: error ?? meError, refresh }
}
