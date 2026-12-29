import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { parseEnv } from 'node:util'

const ROOT = join(import.meta.dirname, '../../../..')
const SEEN_FILE = join(ROOT, '.play/seen.json')
const DEFAULT_SERVER_URL = 'http://127.0.0.1:3000'
const READ_TIMEOUT_MS = 10_000
// Longer than the server waits for a transaction
const ACTION_TIMEOUT_MS = 60_000

export class GameError extends Error {
  constructor(code, message) {
    super(message)
    this.code = code
  }
}

function readEnvFile(path) {
  try {
    return parseEnv(readFileSync(join(ROOT, path), 'utf8'))
  } catch (error) {
    if (error.code === 'ENOENT') return {}
    throw new GameError('InvalidConfig', `${path} can't be read`)
  }
}

// server/.env also holds the person's token and both keys: only Claude's token leaves this function.
function loadConfig() {
  const sources = [
    ['the environment', () => process.env],
    ['.play/claude.env', () => readEnvFile('.play/claude.env')],
    ['server/.env', () => readEnvFile('server/.env')],
  ]
  for (const [source, read] of sources) {
    const { CLAUDE_TOKEN: token, SERVER_URL, LISTEN } = read()
    if (token) {
      const url =
        process.env.SERVER_URL || SERVER_URL || (LISTEN ? `http://${LISTEN}` : DEFAULT_SERVER_URL)
      if (!URL.canParse(url)) throw new GameError('InvalidConfig', 'SERVER_URL is not a URL')
      return { source, token, url }
    }
  }
  throw new GameError(
    'NoToken',
    'CLAUDE_TOKEN is not in the environment, .play/claude.env or server/.env'
  )
}

let config

async function request(method, path, body) {
  config ??= loadConfig()
  const reading = method === 'GET'

  let response, answer
  try {
    response = await fetch(new URL(path, config.url), {
      method,
      headers: {
        authorization: `Bearer ${config.token}`,
        ...(body && { 'content-type': 'application/json' }),
      },
      body: body && JSON.stringify(body),
      redirect: 'error',
      signal: AbortSignal.timeout(reading ? READ_TIMEOUT_MS : ACTION_TIMEOUT_MS),
    })
    answer = await response.json()
  } catch (error) {
    if (reading || error.cause?.code === 'ECONNREFUSED') {
      throw new GameError('ServerUnavailable', 'The game server is unreachable')
    }
    throw new GameError('TransactionUnconfirmed', 'The server did not confirm the action')
  }
  if (response.ok) return answer

  const { code = 'UnknownError', message = `The server answered ${response.status}` } =
    answer?.error ?? {}
  if (code === 'Unauthorized') {
    throw new GameError(code, `The server refused the CLAUDE_TOKEN from ${config.source}`)
  }
  throw new GameError(code, message)
}

let me
export const getMe = async () => (me ??= await request('GET', '/v1/me'))
export const getGames = offset => request('GET', `/v1/games?offset=${offset}&limit=100`)
export const getGame = id => request('GET', `/v1/games/${id}`)
export const getScoring = id => request('GET', `/v1/games/${id}/scoring`)
export const joinGame = id => request('POST', `/v1/games/${id}/join`)
export const sendAction = (id, action) => request('POST', `/v1/games/${id}/actions`, action)

function readSeen() {
  try {
    return JSON.parse(readFileSync(SEEN_FILE, 'utf8'))
  } catch {
    return {}
  }
}

/** Remembers the move count of the position just printed. */
export function saveSeen(game) {
  mkdirSync(dirname(SEEN_FILE), { recursive: true })
  const seen = { ...readSeen(), [game.address]: game.state.moveCount }
  writeFileSync(SEEN_FILE, JSON.stringify(seen))
}

/** The move count last printed, so that the server refuses an action on a position not seen yet. */
export function lastSeen(game) {
  const moveCount = readSeen()[game.address]
  if (moveCount === undefined) {
    throw new GameError('StaleMoveCount', `Game ${game.id} has not been printed yet`)
  }
  return moveCount
}
