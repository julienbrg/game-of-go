export type Color = 'black' | 'white'

export type LastMove =
  { type: 'play'; color: Color; x: number; y: number } | { type: 'pass'; color: Color }

export type GameState = {
  /** 19 strings of 19 characters: `board[y][x]` is `.`, `B` or `W` */
  board: string[]
  phase: 'playing' | 'scoring' | 'finished'
  turn: Color | null
  /** Unix seconds */
  turnDeadline: number | null
  moveCount: number
  disputed: boolean
  /** Stones each player has captured */
  captures: Record<Color, number>
  lastMove: LastMove | null
  result: {
    outcome: 'blackWins' | 'whiteWins' | 'draw' | 'canceled'
    reason: 'score' | 'resignation' | 'timeout' | 'agreement'
    score: Record<Color, number> | null
  } | null
}

export type Game = {
  id: number
  status: 'open' | 'started' | 'withdrawn'
  /** The game's Go contract, once it has started */
  address: string | null
  opener: string
  black: string | null
  white: string | null
  options: { moveTimeLimit: number; komi: number; handicap: number }
  state: GameState | null
}

export type GameSummary = Omit<Game, 'state'>

/** The score proposed once play has ended, until both players accept it or one disputes it. */
export type Scoring = {
  moveCount: number
  score: Record<Color, number>
  /** Stones to be removed from the board */
  dead: { x: number; y: number }[]
  accepted: Record<Color, boolean>
}

export type Me = { address: string; opponent: string }

export type Action =
  | { type: 'play'; x: number; y: number; moveCount: number }
  | { type: 'pass' | 'acceptScore' | 'disputeScore'; moveCount: number }
  | { type: 'resign' }

export class ApiError extends Error {
  constructor(readonly code: string) {
    super(code)
    this.name = 'ApiError'
  }
}

export function errorCode(error: unknown) {
  return error instanceof ApiError ? error.code : 'Unknown'
}

async function request<T>(path: string, body?: unknown): Promise<T> {
  let response: Response
  try {
    response = await fetch(
      `/api/v1${path}`,
      body === undefined
        ? undefined
        : {
            method: 'POST',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify(body),
          }
    )
  } catch {
    throw new ApiError('ServerUnavailable')
  }

  const json = await response.json().catch(() => null)
  if (!response.ok || json === null) throw new ApiError(json?.error?.code ?? 'Unknown')
  return json
}

export const getMe = () => request<Me>('/me')

/** `ref` is the id of a game, or the address of a started one. */
export const getGame = (ref: string) => request<Game>(`/games/${ref}`)

/** Fails with `NotInScoringPhase` unless a score is proposed. */
export const getScoring = (ref: string) => request<Scoring>(`/games/${ref}/scoring`)

/** The newest games first. */
export const getGames = () => request<{ total: number; games: GameSummary[] }>('/games')

export const openGame = (color: Color, opponent: string) =>
  request<{ id: number }>('/games', { color, opponent, komi: 7.5, handicap: 0 })

export const sendAction = (id: number, action: Action) =>
  request<{ transaction: string }>(`/games/${id}/actions`, action)
