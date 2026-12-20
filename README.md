# alertfix

Turns Alertmanager alerts into pull requests. When an alert fires, a headless [Claude Code](https://docs.claude.com/en/docs/claude-code) session runs on your machine, in a fresh worktree of the repository the alert names, finds the cause and commits a fix. alertfix then pushes the branch and opens a PR. The agent never merges. alertfix merges the PR itself only when the agent calls the fix trivial, every changed file matches the alert's `autofix_merge_paths`, and the PR's checks pass. Everything else waits for your review, and with `ALERTFIX_NOTIFY_URL` set, alertfix posts a message there for it and for every alert it could not fix.

It runs as your user, so the agent uses your Claude subscription, your `gh` login, your MCP servers, Docker and whatever else your development machine already has.

## How an alert flows

1. Alertmanager POSTs the notification to [webhook](https://github.com/adnanh/webhook), which checks the bearer token and starts `alertfix` with the payload.
2. `alertfix` takes a lock, so alerts are fixed one at a time, and runs `fix-alert` for each firing alert.
3. `fix-alert` skips an alert it already handled (same fingerprint and start time), updates a bare clone of the repo under `~/.cache/alertfix`, and creates a worktree on `alertfix/<alertname>-<fingerprint>` from the default branch. It copies the files in `~/.config/alertfix/repos/<owner>/<repo>/` (a local `.env`, say) into the worktree.
4. Claude Code gets the alert's summary, description and labels as its task, and answers with a verdict (`trivial`, `review` or `unfixed`) and a PR title.
5. If the agent committed anything, the branch is pushed and a PR opened. A `trivial` fix whose files all match `autofix_merge_paths` is merged once its checks pass; any other PR is left for you. The PR description is the agent's logline on what broke and what the fix changes, plus why alertfix did not merge it. The worktree is removed either way.

Logs go to `~/.local/state/alertfix/alertfix.log`, including the agent's full JSON result.

## The alert contract

| Field | Kind | Required | Meaning |
|---|---|---|---|
| `autofix_repo` | label | yes | GitHub repository to fix, `owner/name`; also what the Alertmanager route matches on |
| `summary` | annotation | no | one line on what broke |
| `description` | annotation | yes | the task: what failed, where its logs are, how to reproduce and confirm the fix |
| `autofix_tools` | annotation | no | extra tools the agent may use, comma-separated, in `--allowedTools` syntax, e.g. `Bash(make test),Bash(docker compose *),WebFetch` |
| `autofix_title_prefix` | annotation | no | put before every PR title with a colon, e.g. `Ingest Fix` makes `Ingest Fix: read the new menu API`; the agent then writes the rest as a plain sentence instead of in the repo's commit style |
| `autofix_merge_paths` | annotation | no | extended regex every changed file of a trivial fix must match for alertfix to merge it after its checks pass, e.g. `^crawlers/\|\.md$`; without it nothing is merged |

The agent runs with `--permission-mode dontAsk`: it may read and edit files and use `git status`, `diff`, `log`, `show`, `add` and `commit`, plus the alert's `autofix_tools`. Anything else is denied. It never pushes; alertfix does.

An example rule:

```yaml
- alert: CrawlFailed
  expr: kube_job_failed{namespace="shop", job_name=~"crawl-.+"} > 0
  labels:
    severity: warning
    autofix_repo: you/shop
  annotations:
    summary: Crawl {{ $labels.job_name }} failed
    description: >-
      The crawl Job {{ $labels.job_name }} failed. Its logs are in Loki at
      {namespace="shop", pod=~"{{ $labels.job_name }}-.+"}. Reproduce it with
      `make crawl`, fix the crawler and confirm with `make test`.
    autofix_tools: Bash(make crawl *),Bash(make test),mcp__grafana__query_loki_logs
    autofix_merge_paths: ^crawlers/|\.md$
```

And its Alertmanager route and receiver. Group by `...` so each alert is its own notification, and keep `repeat_interval` long: a run takes a while, and an alert alertfix already handled is skipped until it fires anew.

```yaml
route:
  routes:
    - receiver: alertfix
      matchers:
        - autofix_repo =~ ".+"
      group_by: ['...']
      repeat_interval: 120h
receivers:
  - name: alertfix
    webhook_configs:
      - url: http://<your machine>:9876/hooks/alertfix
        http_config:
          authorization:
            credentials_file: /etc/alertmanager/secrets/alertfix/token
        send_resolved: false
```

## Install

Needs Linux with systemd, plus `webhook`, `jq`, `git`, an authenticated `gh` that can push to the repos, and a logged-in `claude`.

```sh
sudo apt install webhook jq
sudo loginctl enable-linger "$USER"   # keep the user service running while you're logged out
make install
```

`make install` copies the scripts to `~/.local/share/alertfix`, installs the `alertfix` user service and, on first install, creates `~/.config/alertfix/env` from `env.example`. Set the token and the listen address there, then `systemctl --user restart alertfix`. Run `make install` again after pulling changes.
