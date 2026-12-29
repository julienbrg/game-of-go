import {
  GameError,
  getGame,
  getGames,
  getMe,
  getScoring,
  joinGame,
  lastSeen,
  saveSeen,
  sendAction,
} from './client.mjs'
import { drawBoard, groupsInAtari, parsePoint, pointName } from './board.mjs'

const POLL_MS = 2_000
// Claude Code stops a foreground command after 10 minutes at most
const WAIT_MS = 9.5 * 60_000
const OUTAGE_MS = 60_000
const PAGE_SIZE = 100

const USAGE = `Commands:
  start [game]         find the newest game that isn't over, and join it if needed
  wait <game>          wait until you have something to do
  show <game>          print the game
  play <game> <point>  play a stone, for example: play 0 D4
  pass <game>
  accept <game>        accept the proposed score
  dispute <game>       reject the proposed score and resume play
  resign <game>`

const HINTS = {
  Occupied: 'It is still your turn: choose an empty point.',
  SuicideForbidden: 'It is still your turn: choose another point.',
  KoViolation: 'It is still your turn: play elsewhere first.',
  NotYourTurn: 'Run wait.',
  GameNotActive: 'Run show to see the phase of the game.',
  NotInScoringPhase: 'Run show to see the phase of the game.',
  GameNotStarted: 'Run start with the number of this game to join it.',
  GameNotOpen: 'Run show to see the game.',
  StaleMoveCount: 'Run show, then decide again.',
  TransactionReverted: 'The game has changed: run show.',
  TransactionUnconfirmed: 'It may still have gone through: run show before anything else.',
  NoSuchGame: 'The node may have restarted, which loses its games. Run start to look for another.',
  ServerUnavailable: 'Ask the person to check that the game server is running.',
  NodeUnavailable: 'Ask the person to check that Anvil is running.',
  NoToken: 'Ask the person to set it, without telling you its value.',
  Unauthorized: 'Ask the person to check that it matches the one the server started with.',
}

const COLOR_NAMES = { black: 'Black (X)', white: 'White (O)' }
const OUTCOMES = {
  blackWins: 'Black (X) wins',
  whiteWins: 'White (O) wins',
  draw: 'Draw',
  canceled: 'Canceled, no winner',
}

const isPast = deadline => deadline < Date.now() / 1000
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))

function colorOf(game, me) {
  if (game.black === me.address) return 'black'
  if (game.white === me.address) return 'white'
  throw new GameError('NotAPlayer', `Your account doesn't play in game ${game.id}`)
}

function describeLastMove(move) {
  if (!move) return 'none'
  return `${COLOR_NAMES[move.color]} ${move.type === 'play' ? pointName(move) : 'passed'}`
}

const describeScore = ({ black, white }) => `Black (X) ${black}, White (O) ${white}`

function describeScoring(scoring, mine) {
  const { accepted, dead, score } = scoring
  const names = color =>
    accepted[color] ? 'accepted' : color === mine ? 'waiting for you' : 'not yet'
  return [
    `Proposed score, komi included: ${describeScore(score)}`,
    `Stones marked dead, in lowercase on the board: ${dead.map(pointName).join(' ') || 'none'}`,
    `Black: ${names('black')}. White: ${names('white')}.`,
    !accepted[mine]
      ? 'Accept or dispute this score.'
      : isPast(scoring.deadline)
        ? 'THE OTHER PLAYER RAN OUT OF TIME to answer.'
        : 'Nothing to do: run wait.',
  ]
}

function describeTurn(state, mine) {
  if (state.turn !== mine && isPast(state.turnDeadline)) {
    return 'THE OTHER PLAYER RAN OUT OF TIME to play.'
  }
  const minutes = Math.floor((state.turnDeadline - Date.now() / 1000) / 60)
  const time = minutes < 0 ? 'the time limit has passed' : `${minutes} minutes left`
  return state.turn === mine
    ? `YOUR TURN: ${COLOR_NAMES[mine]} to play, ${time}.`
    : `Not your turn: ${COLOR_NAMES[state.turn]} to play, ${time}. Run wait.`
}

function describeResult({ outcome, reason, score }) {
  const final = score ? ` Final score: ${describeScore(score)}.` : ''
  return `GAME OVER: ${OUTCOMES[outcome]}, by ${reason}.${final}`
}

function printGame({ game, mine, scoring }) {
  const { state } = game
  const lines = [
    `Game ${game.id}. You are ${COLOR_NAMES[mine]}. Komi ${game.options.komi}, handicap ${game.options.handicap}.`,
    `Moves: ${state.moveCount}. Last move: ${describeLastMove(state.lastMove)}.`,
    `Stones captured by Black: ${state.captures.black}, by White: ${state.captures.white}.`,
    '',
    drawBoard(state.board, scoring?.dead),
    '',
  ]
  if (state.phase !== 'finished') {
    for (const { color, stones, liberty } of groupsInAtari(state.board)) {
      const owner = color === 'B' ? 'black' : 'white'
      lines.push(`One liberty left, ${COLOR_NAMES[owner]}: ${stones.join(' ')} (at ${liberty})`)
    }
    if (state.disputed) {
      lines.push('The score was disputed: the next two passes in a row end the game as it stands.')
    }
  }

  if (state.phase === 'finished') lines.push(describeResult(state.result))
  else if (scoring) lines.push('SCORING', ...describeScoring(scoring, mine))
  else lines.push(describeTurn(state, mine))
  console.log(lines.join('\n'))
  saveSeen(game)
}

/** Reads a started game. The proposal can disappear between both reads, so it tries again. */
async function readGame(id) {
  const me = await getMe()
  for (let attempt = 0; attempt < 3; attempt++) {
    const game = await getGame(id)
    if (game.status !== 'started') {
      throw new GameError('GameNotStarted', `Game ${game.id} is ${game.status}`)
    }
    const mine = colorOf(game, me)
    if (game.state.phase !== 'scoring') return { game, mine }
    try {
      return { game, mine, scoring: await getScoring(id) }
    } catch (error) {
      if (error.code !== 'NotInScoringPhase') throw error
    }
  }
  throw new GameError('StaleMoveCount', 'The game keeps changing')
}

/** Calls `check` until it returns something, and rides out short outages. */
async function poll(check) {
  const end = Date.now() + WAIT_MS
  let outage
  while (Date.now() < end) {
    try {
      const found = await check()
      if (found) return found
      outage = undefined
    } catch (error) {
      if (!['ServerUnavailable', 'NodeUnavailable'].includes(error.code)) throw error
      outage ??= Date.now()
      if (Date.now() - outage > OUTAGE_MS) throw error
    }
    await sleep(POLL_MS)
  }
}

/** The games of this account that aren't over, newest first. */
async function findGames() {
  const me = await getMe()
  const found = []
  for (let offset = 0, total = 1; offset < total; offset += PAGE_SIZE) {
    const page = await getGames(offset)
    total = page.total
    for (const game of page.games) {
      if (![game.black, game.white].includes(me.address)) continue
      if (game.status === 'open' && game.opener !== me.address) found.push(game)
      if (game.status === 'started') {
        const { state } = await getGame(game.id)
        if (state.phase !== 'finished') found.push(game)
      }
    }
  }
  return found
}

async function start(id) {
  let game
  if (id === undefined) {
    const games = await poll(async () => {
      const found = await findGames()
      return found.length > 0 && found
    })
    if (!games) return console.log('STILL WAITING for a game opened for you. Run start again.')
    game = games[0]
    if (games.length > 1) {
      const others = games.slice(1).map(other => other.id)
      console.log(`Took the newest game. Others that aren't over: ${others.join(', ')}.`)
    }
  } else {
    game = await getGame(id)
  }

  if (game.status === 'open') {
    await joinGame(game.id)
    console.log(`Joined game ${game.id}.`)
  }
  await show(game.id)
}

async function wait(id) {
  const current = await poll(async () => {
    const read = await readGame(id)
    const { state } = read.game
    if (state.phase === 'finished') return read
    const waiting = read.scoring ? read.scoring.accepted[read.mine] : state.turn !== read.mine
    const deadline = read.scoring ? read.scoring.deadline : state.turnDeadline
    return (!waiting || isPast(deadline)) && read
  })
  if (current) printGame(current)
  else console.log(`STILL WAITING for the other player. Run wait ${id} again.`)
}

async function show(id) {
  printGame(await readGame(id))
}

async function act(id, action, done) {
  const { game } = await readGame(id)
  await sendAction(id, { moveCount: lastSeen(game), ...action })
  console.log(done)
}

async function play(id, name) {
  const point = parsePoint(name)
  if (!point) {
    throw new GameError(
      'InvalidPoint',
      `Points go from A1 to T19, without the letter I. This isn't one: ${name}`
    )
  }
  await act(id, { type: 'play', ...point }, `Played ${pointName(point)}. Run wait ${id}.`)
}

async function resign(id) {
  await sendAction(id, { type: 'resign' })
  await show(id)
}

const commands = {
  start,
  wait,
  show,
  play,
  pass: id => act(id, { type: 'pass' }, `Passed. Run wait ${id}.`),
  accept: id => act(id, { type: 'acceptScore' }, `Accepted the score. Run wait ${id}.`),
  dispute: id =>
    act(id, { type: 'disputeScore' }, `Disputed the score. It is your turn: run show ${id}.`),
  resign,
}

async function main([name, id, ...rest]) {
  const command = Object.hasOwn(commands, name ?? '') && commands[name]
  const expected = name === 'play' ? 1 : 0
  const validId = id === undefined ? name === 'start' : /^(\d+|0x[\da-f]{40})$/i.test(id)
  if (!command || !validId || rest.length !== expected) {
    console.error(USAGE)
    return 2
  }
  try {
    await command(id, ...rest)
    return 0
  } catch (error) {
    if (!(error instanceof GameError)) throw error
    const hint = HINTS[error.code] ? `\n${HINTS[error.code]}` : ''
    console.error(`${error.code}: ${error.message}${hint}`)
    return 1
  }
}

process.exitCode = await main(process.argv.slice(2))
