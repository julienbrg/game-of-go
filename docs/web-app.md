# Web app

The web app opens a game and plays it to the end in the browser. It is a [Next.js](https://nextjs.org/) app built from the [genji](https://github.com/w3hc/genji) template, and it reaches the contracts through the [server](server.md).

`scripts/play.sh` starts it with everything else. This page explains how to start it on its own, and how it works.

## Start

You need [Node.js](https://nodejs.org/) 24.22.1 or later, [pnpm](https://pnpm.io/) and a running [server](server.md#start). From `web/`:

```shell
cp .env.example .env
pnpm install
```

Set `PLAYER_TOKEN` in `.env`, then start the app:

```shell
pnpm dev
```

Open http://localhost:3001. The home page shows whether the server and its Ethereum node are reachable.

## Settings

The browser calls `/api/v1/*` on the web app, which forwards to the server and adds the player's token. The settings are in `.env`:

| Variable | Purpose |
| --- | --- |
| `SERVER_URL` | Address of the server, `http://127.0.0.1:3000` by default |
| `PLAYER_TOKEN` | The player's API token, the same as `PLAYER_TOKEN` in `server/.env`. Never sent to the browser |
| `BASE_URL` | Address of the web app in links and page metadata, `http://localhost:3001` by default. Set it before `pnpm build` too |

Anyone who can open the web app acts as the player, so it only listens on localhost.

## Open a game

The home page opens a game against the server's other account, as Black or White, with a 7.5 komi, no handicap and 3 days per move.

The game waits at `/games/<id>` until the opponent joins, which can be [Claude](play-against-claude.md). It then moves to `/<address>`, the address of its `Go` contract.

## Play

Click a point to play there, or move with the arrow keys and press Enter. You can also pass, or resign at any time. The page follows the opponent's moves on its own.

## End the game

After two passes in a row, the page shows the proposed score and marks the stones considered dead with a cross. Accept it, or dispute it to resume play: a game can only be disputed once, and then every stone left on the board counts. The [rules](rules.md#end-of-play-and-scoring) explain the score.

Claiming a timeout and finalizing a score the opponent doesn't answer are only possible through the [server](server.md#play) for now.
