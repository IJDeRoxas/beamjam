# Beamjam

Beamjam is a collaborative listening room for YouTube: everyone in a room hears
the same song at the same moment, and anyone can add to the queue.

Live at https://beamjam.gigalixirapp.com/

## Features

- **Shared rooms** with a public link - listeners do not need an account to
  watch, only to manage rooms.
- **Synchronized playback** - one listener is the leader and reports its
  position; every other player follows and corrects itself when it drifts.
  The host can force a resync from Host settings.
- **Queue** - search YouTube, add, remove, reorder and jump to songs, with
  shuffle, repeat and previous/next history.
- **Discover mode** - when the queue runs out, keeps playing similar songs
  (MusicBrainz metadata + YouTube search) without polluting the queue.
- **DJ mode** - the host can lock the queue and playback controls so only they
  control the music.
- **Presence** - live listener count, with the first joined listener elected as
  the playback leader.
- **Small delights** - per-viewer blinds over the video, volume fades on
  play/pause, keyboard and media-key shortcuts, share modal.

## Stack

Elixir / Phoenix LiveView, PostgreSQL, Tailwind CSS v4, esbuild, the YouTube
IFrame Player API, MusicBrainz, deployed on Gigalixir.

## Local development

Requires Elixir 1.17, Erlang 26 and PostgreSQL (see `.tool-versions`).

```sh
mix setup
mix phx.server
```

Visit [localhost:4001](http://localhost:4001) (or the LAN address printed
when the server boots - it binds all interfaces). Set `PORT` to use a
different port.

Optional integrations:

- `YOUTUBE_API_KEY` - enables song search and Discover. Without it the rest of
  the app still runs.
- `GMAIL_USERNAME` + `GMAIL_APP_PASSWORD` - enables outgoing mail (account
  confirmation). In development mail is shown locally instead.

Local secrets belong in `config/dev.secret.exs` (git-ignored), e.g.:

```elixir
import Config

config :beamjam, :youtube_api_key, "your-youtube-data-api-key"
config :beamjam, Beamjam.Repo, username: "postgres", password: "postgres"
```

## Tests

```sh
mix test
mix precommit   # compile with warnings as errors, format, test
```

## Deployment

See [deploy.md](deploy.md) for the Gigalixir CLI setup, configuration,
migrations, deploys, rollbacks and limits.

## License

[MIT](LICENSE) © 2026 IJDeRoxas
