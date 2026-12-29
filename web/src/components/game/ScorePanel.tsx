'use client'

import { Flex, Text, VStack } from '@chakra-ui/react'
import { Button } from '@/components/ui/button'
import { useTranslation } from '@/hooks/useTranslation'
import type { Action, Color, Scoring } from '@/utils/api'

type ScoresProps = {
  title: string
  score: Record<Color, number>
  accepted?: Record<Color, boolean>
}

export function Scores({ title, score, accepted }: ScoresProps) {
  const t = useTranslation().game
  return (
    <VStack gap={1} textAlign="center">
      <Text color="gray.400">{title}</Text>
      <Flex gap={8} justify="center">
        {(['black', 'white'] as const).map(color => (
          <div key={color}>
            <Text fontSize="lg" fontWeight="bold">
              {t[color]}: {score[color]}
            </Text>
            {accepted && (
              <Text fontSize="sm" color={accepted[color] ? 'green.400' : 'gray.400'}>
                {accepted[color] ? t.accepted : t.unanswered}
              </Text>
            )}
          </div>
        ))}
      </Flex>
    </VStack>
  )
}

type ScorePanelProps = {
  scoring: Scoring
  /** The player's color, or null for someone who only watches */
  mine: Color | null
  disabled: boolean
  onAct: (action: Action) => void
}

export function ScorePanel({ scoring, mine, disabled, onAct }: ScorePanelProps) {
  const t = useTranslation().game
  const { moveCount } = scoring

  return (
    <VStack gap={3} maxW="600px" textAlign="center">
      <Scores title={t.proposedScore} score={scoring.score} accepted={scoring.accepted} />
      <Text fontSize="sm">{t.deadHint}</Text>
      {mine && (
        <>
          <Flex gap={3} wrap="wrap" justify="center">
            <Button
              colorPalette="blue"
              disabled={disabled || scoring.accepted[mine]}
              onClick={() => onAct({ type: 'acceptScore', moveCount })}
            >
              {t.accept}
            </Button>
            <Button
              variant="outline"
              disabled={disabled}
              aria-describedby="dispute-hint"
              onClick={() => onAct({ type: 'disputeScore', moveCount })}
            >
              {t.dispute}
            </Button>
          </Flex>
          <Text id="dispute-hint" fontSize="sm" color="gray.400">
            {t.disputeHint}
          </Text>
        </>
      )}
    </VStack>
  )
}
