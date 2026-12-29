'use client'

import { Box, Flex, Heading, Link, Text, VStack } from '@chakra-ui/react'
import { useRouter } from 'next/navigation'
import { useEffect, useRef, useState } from 'react'
import { Button } from '@/components/ui/button'
import { useGame } from '@/hooks/useGame'
import { useTranslation } from '@/hooks/useTranslation'
import type { Action, Color, Game, GameState, Me, Scoring } from '@/utils/api'
import { errorCode, sendAction } from '@/utils/api'
import { pointLabel } from '@/utils/board'
import { Board } from './Board'
import { ResignButton } from './ResignButton'
import { ScorePanel, Scores } from './ScorePanel'
import { errorMessage } from './errorMessage'

type StartedGame = Game & { address: string; state: GameState }

const isStarted = (game: Game): game is StartedGame => game.address !== null && game.state !== null

/** `gameRef` is the id of a game, or the address of its contract once it has started. */
export function GamePage({ gameRef, baseUrl }: { gameRef: string; baseUrl: string }) {
  const t = useTranslation().game
  const router = useRouter()
  const { game, scoring, me, error, refresh } = useGame(gameRef)
  const address = game?.address

  useEffect(() => {
    if (address && address.toLowerCase() !== gameRef.toLowerCase()) router.replace(`/${address}`)
  }, [address, gameRef, router])

  if (!game || error === 'NoSuchGame') {
    return (
      <Text role="status" py={20} textAlign="center">
        {error ? errorMessage(t, error) : t.loading}
      </Text>
    )
  }

  return (
    <VStack gap={4} py={6}>
      <Heading as="h1" size="lg">
        {t.gameTitle(game.id)}
      </Heading>
      {error && (
        <Text role="alert" color="orange.400" textAlign="center">
          {errorMessage(t, error)}
        </Text>
      )}
      {isStarted(game) ? (
        <StartedGameView game={game} scoring={scoring} me={me} refresh={refresh} />
      ) : (
        <VStack role="status" gap={2} py={10} textAlign="center">
          <Text fontSize="lg">{game.status === 'withdrawn' ? t.withdrawn : t.waiting}</Text>
          {game.status === 'open' && <Text color="gray.400">{t.waitingHint}</Text>}
        </VStack>
      )}
      <GameLink url={`${baseUrl}/${game.address ?? `games/${game.id}`}`} />
    </VStack>
  )
}

function GameLink({ url }: { url: string }) {
  const t = useTranslation().game
  return (
    <Text fontSize="sm" color="gray.400" textAlign="center" wordBreak="break-all">
      {t.link}: <Link href={url}>{url}</Link>
    </Text>
  )
}

type StartedGameViewProps = {
  game: StartedGame
  scoring: Scoring | null
  me: Me | null
  refresh: () => Promise<void>
}

function StartedGameView({ game, scoring, me, refresh }: StartedGameViewProps) {
  const t = useTranslation().game
  const [sending, setSending] = useState<Action | null>(null)
  const [failure, setFailure] = useState<string | null>(null)
  // State updates come too late to stop the second click of a double click
  const busy = useRef(false)

  const { state } = game
  const colorOf = (address?: string): Color | null =>
    address === undefined
      ? null
      : address === game.black
        ? 'black'
        : address === game.white
          ? 'white'
          : null
  const mine = colorOf(me?.address)
  const claude = colorOf(me?.opponent)
  const myTurn = mine !== null && state.turn === mine
  const { lastMove, result } = state

  const act = async (action: Action) => {
    if (busy.current) return
    busy.current = true
    setSending(action)
    setFailure(null)
    try {
      await sendAction(game.id, action)
    } catch (error) {
      setFailure(errorCode(error))
    }
    await refresh()
    setSending(null)
    busy.current = false
  }

  let status = t.ended
  if (state.turn) {
    status = myTurn ? t.yourTurn : { black: t.blackToPlay, white: t.whiteToPlay }[state.turn]
  } else if (result) {
    status = t.outcomes[result.outcome]
  }

  let detail = null
  if (result) {
    detail = t.reasons[result.reason]
  } else if (lastMove?.type === 'pass') {
    detail = { black: t.blackPassed, white: t.whitePassed }[lastMove.color]
  } else if (lastMove) {
    const played = { black: t.blackPlayed, white: t.whitePlayed }[lastMove.color]
    detail = played(pointLabel(lastMove.x, lastMove.y))
  }

  return (
    <>
      <Flex gap={8} wrap="wrap" justify="center">
        {(['black', 'white'] as const).map(color => (
          <PlayerInfo
            key={color}
            color={color}
            name={color === mine ? t.you : color === claude ? t.claude : null}
            captures={state.captures[color]}
            toPlay={state.turn === color}
          />
        ))}
      </Flex>
      <VStack role="status" gap={0} textAlign="center">
        <Text fontWeight="bold">{status}</Text>
        <Text fontSize="sm" color="gray.400" minH="1.5em">
          {detail}
        </Text>
      </VStack>
      {result?.score && <Scores title={t.finalScore} score={result.score} />}
      {state.phase === 'scoring' && scoring && (
        <ScorePanel scoring={scoring} mine={mine} disabled={sending !== null} onAct={act} />
      )}
      {state.phase === 'playing' && state.disputed && (
        <Text fontSize="sm" maxW="600px" textAlign="center">
          {t.disputed}
        </Text>
      )}
      {me && !mine && <Text color="gray.400">{t.notAPlayer}</Text>}
      <Text role="alert" color="red.400" minH="1.5em" textAlign="center">
        {failure && errorMessage(t, failure)}
      </Text>
      <Board
        board={state.board}
        lastMove={lastMove?.type === 'play' ? lastMove : null}
        dead={scoring?.dead ?? []}
        pending={sending?.type === 'play' && mine ? { ...sending, color: mine } : null}
        playable={myTurn && !sending}
        onPlay={point => act({ type: 'play', ...point, moveCount: state.moveCount })}
      />
      {mine && !result && (
        <Flex gap={3}>
          {state.phase === 'playing' && (
            <Button
              variant="outline"
              disabled={!myTurn || sending !== null}
              onClick={() => act({ type: 'pass', moveCount: state.moveCount })}
            >
              {t.pass}
            </Button>
          )}
          <ResignButton disabled={sending !== null} onResign={() => act({ type: 'resign' })} />
        </Flex>
      )}
    </>
  )
}

type PlayerInfoProps = { color: Color; name: string | null; captures: number; toPlay: boolean }

function PlayerInfo({ color, name, captures, toPlay }: PlayerInfoProps) {
  const t = useTranslation().game
  return (
    <Flex align="center" gap={3} opacity={toPlay ? 1 : 0.7}>
      <Box
        boxSize={5}
        borderRadius="full"
        borderWidth="1px"
        borderColor="gray.400"
        bg={color === 'black' ? '#0b0d12' : '#f7fafc'}
      />
      <Box>
        <Text fontWeight={toPlay ? 'bold' : 'normal'}>
          {t[color]}
          {name && ` · ${name}`}
        </Text>
        <Text fontSize="sm" color="gray.400">
          {t.captures}: {captures}
        </Text>
      </Box>
    </Flex>
  )
}
