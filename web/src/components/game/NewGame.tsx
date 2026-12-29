'use client'

import { Box, Flex, Heading, Text, VStack } from '@chakra-ui/react'
import { useRouter } from 'next/navigation'
import { type FormEvent, useRef, useState } from 'react'
import { Button } from '@/components/ui/button'
import { useTranslation } from '@/hooks/useTranslation'
import { brandColors } from '@/theme'
import { type Color, errorCode, getMe, openGame } from '@/utils/api'
import { errorMessage } from './errorMessage'

export function NewGame() {
  const t = useTranslation().game
  const router = useRouter()
  const [color, setColor] = useState<Color>('black')
  const [opening, setOpening] = useState(false)
  const [failure, setFailure] = useState<string | null>(null)
  // State updates come too late to stop the second click of a double click
  const busy = useRef(false)

  const open = async (event: FormEvent) => {
    event.preventDefault()
    if (busy.current) return
    busy.current = true
    setOpening(true)
    setFailure(null)
    try {
      const { opponent } = await getMe()
      const { id } = await openGame(color, opponent)
      router.push(`/games/${id}`)
    } catch (error) {
      setFailure(errorCode(error))
      setOpening(false)
      busy.current = false
    }
  }

  return (
    <form onSubmit={open}>
      <VStack gap={5}>
        <Heading as="h2" size="md">
          {t.newGame}
        </Heading>
        <Box as="fieldset" border="none">
          <Text as="legend" mx="auto" mb={2} color="gray.400">
            {t.yourColor}
          </Text>
          <Flex gap={6} justify="center">
            {(['black', 'white'] as const).map(value => (
              <Flex as="label" key={value} align="center" gap={2} cursor="pointer">
                <input
                  type="radio"
                  name="color"
                  value={value}
                  checked={color === value}
                  onChange={() => setColor(value)}
                />
                {t[value]}
              </Flex>
            ))}
          </Flex>
        </Box>
        <Button
          type="submit"
          bg={brandColors.primary}
          color="white"
          _hover={{ bg: brandColors.secondary }}
          loading={opening}
        >
          {t.start}
        </Button>
        <Text role="alert" color="red.400" minH="1.5em">
          {failure && errorMessage(t, failure)}
        </Text>
      </VStack>
    </form>
  )
}
