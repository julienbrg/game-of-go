# Play against Claude

This guide starts a local game in the browser against [Claude](https://www.anthropic.com/claude) Opus 5.6, which plays from a [Claude Code](https://code.claude.com/docs/en/overview) session. Claude chooses every move itself, with no Go engine.

The [rules](rules.md) are described separately. For an example, see the [very first game](very-first-game.md).

## Install

You need:

- [Foundry](https://getfoundry.sh/)
- [Rust](https://rustup.rs/)
- [Node.js](https://nodejs.org/) 24.22.1 or later
- [pnpm](https://pnpm.io/)
- [Claude Code](https://code.claude.com/docs/en/overview)

Clone the repository with its submodules:

```shell
git clone --recurse-submodules https://github.com/julienbrg/game-of-go.git
cd game-of-go
```

## Start

```shell
./scripts/play.sh
```

This command builds what has changed, starts an Anvil node, deploys the factory, then starts the server and the web app. The first start can take several minutes, and needs Internet access.

It needs ports 8545, 3000 and 3001. It creates new API tokens each time, and doesn't use or change your `.env` files. The logs are in `.play/logs/`.

## Play

1. Open http://localhost:3001 and start a game as Black or White.
2. In another terminal, start Claude Code from the root of the repository and type `/play-go`. Claude joins the newest game opened for it, waits for its turns and plays until the game is over. To pick a game, add its number: `/play-go 0`.
3. Answer on the board, and leave the Claude Code session open while you play.

If the session stops, type `/play-go` again, in the same session or a new one: Claude resumes the game.

[Web app](web-app.md#play) describes the board and the end of the game.

## Stop

Ctrl-C stops everything. **Stopping Anvil loses the games**, since they only exist on that node.

## The skill

[`/play-go`](../.claude/skills/play-go/SKILL.md) is a Claude Code skill. It works with the [server](server.md) however you started it, and looks for its API token, `CLAUDE_TOKEN`, in this order:

1. the environment
2. `.play/claude.env`, which `scripts/play.sh` writes, and deletes when it stops
3. `server/.env`

It doesn't use your token or either private key.

## Start each part yourself

1. [Deploy the factory](get-started.md#deploy-the-factory) on a local node
2. [Start the server](server.md#start)
3. [Start the web app](web-app.md#start)
