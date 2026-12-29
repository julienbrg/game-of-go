'use client'

import { Heading, Text, VStack } from '@chakra-ui/react'
import { useEffect, useState } from 'react'
import { NewGame } from '@/components/game/NewGame'
import { useTranslation } from '@/hooks/useTranslation'

const REFRESH_MS = 5_000

type ServerStatus = 'checking' | 'reachable' | 'nodeUnreachable' | 'unreachable'

const statusColors: Record<ServerStatus, string> = {
  checking: 'gray.400',
  reachable: 'green.400',
  nodeUnreachable: 'orange.400',
  unreachable: 'red.400',
}

async function fetchServerStatus(): Promise<ServerStatus> {
  try {
    const response = await fetch('/api/v1/health')
    if (response.ok) return 'reachable'
    return response.status === 503 ? 'nodeUnreachable' : 'unreachable'
  } catch {
    return 'unreachable'
  }
}

export default function Home() {
  const t = useTranslation()
  const [status, setStatus] = useState<ServerStatus>('checking')

  useEffect(() => {
    let cancelled = false
    let timer: ReturnType<typeof setTimeout>

    const refresh = async () => {
      const next = await fetchServerStatus()
      if (cancelled) return
      setStatus(next)
      timer = setTimeout(refresh, REFRESH_MS)
    }

    refresh()

    return () => {
      cancelled = true
      clearTimeout(timer)
    }
  }, [])

  return (
    <VStack gap={8} py={20} textAlign="center">
      <Heading as="h1" size="xl">
        Game of Go
      </Heading>
      <Text role="status" color={statusColors[status]}>
        {t.home.serverStatus[status]}
      </Text>
      <NewGame />
    </VStack>
  )
}
