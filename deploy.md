# Deploying Beamjam

Beamjam runs on [Gigalixir](https://gigalixir.com) as a Phoenix release.

- App: `beamjam`
- URL: https://beamjam.gigalixirapp.com/
- Deploy remote: `gigalixir` -> `https://git.gigalixir.com/beamjam.git`
- Source remote: `origin` -> `git@github.com:IJDeRoxas/beamjam.git`

A deploy is just a `git push` to the `gigalixir` remote. Gigalixir builds the
release from the pushed commit, uploads the slug, and rolls out the new
version without downtime.

## 1. Install the CLI

The CLI is a Python package, so install it with `pip` (or `pipx`, which keeps
it isolated):

```sh
pip3 install gigalixir
# or
pipx install gigalixir
```

Check it and log in:

```sh
gigalixir --version
gigalixir login
```

`gigalixir login` stores an API key in `~/.netrc`, which is also what the git
remote uses to authenticate pushes.

## 2. Connect the repository

The remote is already configured in this repo:

```sh
git remote -v
# gigalixir  https://git.gigalixir.com/beamjam.git/ (fetch)
# gigalixir  https://git.gigalixir.com/beamjam.git/ (push)
```

If you ever need to recreate it (new machine, new app, staging):

```sh
gigalixir git:remote beamjam
# or manually
git remote add gigalixir https://git.gigalixir.com/beamjam.git
```

## 3. First-time app setup

Only needed when creating the app or a new environment, not for regular
deploys:

```sh
# Create the app (adds the gigalixir git remote)
gigalixir create --name beamjam

# Create a database. On the free tier:
gigalixir pg:create --free

# Confirm DATABASE_URL was set
gigalixir config:get DATABASE_URL
```

## 4. Configuration

Config vars are read in `config/runtime.exs`. Set them with:

```sh
gigalixir config:set KEY=value -a beamjam
gigalixir config -a beamjam          # list them
gigalixir config:unset KEY -a beamjam
```

| Variable | Purpose |
| --- | --- |
| `DATABASE_URL` | Postgres connection, set by `gigalixir pg:create` |
| `SECRET_KEY_BASE` | Signs cookies and sessions. Generate with `mix phx.gen.secret` |
| `PHX_HOST` | Public host, e.g. `beamjam.gigalixirapp.com` |
| `PHX_SERVER` | `true`, so the release starts the web endpoint |
| `POOL_SIZE` | Database pool size. Keep it at `2` on the free-tier database |
| `YOUTUBE_API_KEY` | Enables YouTube song search |
| `GMAIL_USERNAME` | Gmail address for outgoing mail (SMTP) |
| `GMAIL_APP_PASSWORD` | Gmail app password (requires 2FA on the account) |

The mailer is only configured when both `GMAIL_*` variables are set. The
platform provides `APP_NAME`, `PORT`, `SOURCE_VERSION` and the
`LIBCLUSTER_*` variables, so do not set those yourself.

Never commit real secrets. Locally they live in `config/dev.secret.exs`
(git-ignored); in production they live in Gigalixir config vars.

## 5. Deploy

From a clean `main` branch:

```sh
mix precommit                     # compile, format, test
git add -A
git commit -m "Your message"
git push origin main              # GitHub
git push gigalixir main           # build + deploy
```

Watch the push output: it streams the build (dependency resolution,
compilation, asset build) and ends with the release and rollout. Verify:

```sh
curl -I https://beamjam.gigalixirapp.com/
```

To deploy a branch without merging it:

```sh
git push gigalixir my-branch:main
```

### What the build does

- `.tool-versions` pins Erlang `26.2.5` and Elixir `1.17.3-otp-26` for the
  Elixir buildpack.
- `compile` is the Gigalixir static build hook: it runs `mix assets.deploy`,
  which builds the Tailwind and esbuild bundles and digests them into
  `priv/static`.
- `config/prod.exs` + `config/runtime.exs` assemble the runtime config from
  the environment variables above.

## 6. Database migrations

Migrations are not run automatically by the deploy. Run them after a deploy
that includes a new migration:

```sh
gigalixir ps:migrate -a beamjam
```

Alternatively, migrations can be run at app startup, but that ties the deploy
to the DB being reachable during boot.

## 7. Day-to-day operations

```sh
gigalixir ps -a beamjam             # replicas and status
gigalixir logs -a beamjam           # tail logs
gigalixir ps:remote_console         # IEx on the running node
gigalixir releases -a beamjam      # list releases
gigalixir releases:rollback -a beamjam   # roll back one release
gigalixir ps:scale --replicas=1 --size=0.5 -a beamjam
```

Releases are kept for one year, so rollback only works within that window.

Custom domains:

```sh
gigalixir domains:add music.example.com -a beamjam
gigalixir domains -a beamjam
```

Remember to update `PHX_HOST` when the public host changes.

## 8. Limits

Platform limits (all tiers):

| Resource | Limit |
| --- | --- |
| Slug size | 500 MB |
| Repo size | 1 GB |
| Build time | 30 minutes per build |
| Disk | 10 GB |
| Bandwidth | 1 TB/month |
| Apps per account | 100 |
| Config vars | 32 KB total |

Free tier specifics:

- One instance up to size `0.5` and one free database (2 connections,
  10,000 rows, no backups, idle connections dropped after 5 minutes).
- Apps are scaled to 0 after 30 days without a deploy.
- Exceeding a replica's memory gets the pod OOMKilled and restarted; CPU is
  throttled.

## 9. Troubleshooting

- **Build fails**: read the build output from the push (it is the only place
  the full log appears). Re-run the same commands locally
  (`MIX_ENV=prod mix compile`, `mix assets.deploy`).
- **Stale build cache**: push with a clean cache:
  ```sh
  git -c http.extraheader="GIGALIXIR-CLEAN: true" push gigalixir main
  ```
- **Slug too large**: check for large checked-in assets; serve them from a CDN
  or outside the release.
- **App restarts / OOMKilled**: `gigalixir logs -a beamjam` shows it. Reduce
  memory use or scale the replica size up.
- **Database connection errors**: check `POOL_SIZE` against the database
  tier's connection limit, and `gigalixir config:get DATABASE_URL`.
- **App not responding after deploy**: `gigalixir ps -a beamjam` and confirm
  the rollout passed health checks; the old release keeps serving until it
  does.
