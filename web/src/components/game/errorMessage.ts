import type { GameTranslations } from '@/translations/game'

const aliases: Record<string, keyof GameTranslations['errors']> = {
  TransactionRefused: 'TransactionFailed',
  TransactionReverted: 'TransactionFailed',
}

export function errorMessage(t: GameTranslations, code: string) {
  const key = aliases[code] ?? code
  return key in t.errors ? t.errors[key as keyof GameTranslations['errors']] : t.errors.Unknown
}
