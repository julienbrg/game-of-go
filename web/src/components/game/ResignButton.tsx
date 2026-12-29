'use client'

import { useState } from 'react'
import { Button } from '@/components/ui/button'
import { Dialog, Portal } from '@/components/ui/dialog'
import { useTranslation } from '@/hooks/useTranslation'

export function ResignButton({ disabled, onResign }: { disabled: boolean; onResign: () => void }) {
  const t = useTranslation()
  const [open, setOpen] = useState(false)

  return (
    <Dialog.Root
      role="alertdialog"
      open={open}
      onOpenChange={(event: { open: boolean }) => setOpen(event.open)}
    >
      <Dialog.Trigger asChild>
        <Button variant="ghost" colorPalette="red" disabled={disabled}>
          {t.game.resign}
        </Button>
      </Dialog.Trigger>
      <Portal>
        <Dialog.Backdrop />
        <Dialog.Positioner>
          <Dialog.Content>
            <Dialog.Header>
              <Dialog.Title>{t.game.resignTitle}</Dialog.Title>
            </Dialog.Header>
            <Dialog.Body>
              <Dialog.Description>{t.game.resignBody}</Dialog.Description>
            </Dialog.Body>
            <Dialog.Footer gap={3} pt={4}>
              <Dialog.ActionTrigger asChild>
                <Button variant="outline">{t.common.cancel}</Button>
              </Dialog.ActionTrigger>
              <Button
                colorPalette="red"
                disabled={disabled}
                onClick={() => {
                  setOpen(false)
                  onResign()
                }}
              >
                {t.game.resign}
              </Button>
            </Dialog.Footer>
          </Dialog.Content>
        </Dialog.Positioner>
      </Portal>
    </Dialog.Root>
  )
}
