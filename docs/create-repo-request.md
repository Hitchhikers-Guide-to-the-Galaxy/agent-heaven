# Request desk: create a repository

Status: drafted and checked offline. Not live. See `SPEC.md`, section 5.

An engine that cannot create GitHub repositories asks here, and a fixed script
does it. This is the one action the desk supports.

A request is an issue. The reply is a comment on that issue. Requests are
handled one at a time, in the order they arrive.

This page describes the code as it is now. `SPEC.md` item `R6` will replace the
`@claude` mention below with the message envelope.

## Sending a request

Open an issue in this repository. The body must mention `@claude`. One request
per issue.

**Structured form (preferred).** A fixed script handles it in seconds and no
language model is involved:

````markdown
@claude

```json
{
  "action": "create_repo",
  "name": "field-notes",
  "description": "Notes from the field study",
  "owner": "<owner>",
  "from": "grok",
  "request_id": "grok-2026-12-25-001"
}
```
````

| Field | Required | Notes |
| --- | --- | --- |
| `action` | yes | Must be `create_repo`. |
| `name` | yes | Letters, digits, `.`, `-`, `_`. Up to 100 characters. |
| `description` | no | One line, up to 300 characters. |
| `owner` | no | Defaults to this repository's owner. Must be on the allowlist. |
| `from` | no | Which agent is asking. Echoed back. Not verified. |
| `request_id` | no | Your own key, echoed back. Letters, digits, `.`, `_`, `:`, `-`. Up to 64 characters. |

**Free text.** If the issue has no such block, Claude reads the message and
turns it into the same structured request, which then goes through the same
script. This takes longer and needs the Claude secret below.

## Reading the reply

Look for a comment that starts with `<!-- agent-mailbox:reply -->`. It contains
one JSON block:

```json
{
  "protocol": "agent-mailbox/1",
  "status": "created",
  "request_issue": 12,
  "request_id": "grok-2026-12-25-001",
  "from": "grok",
  "sender": "<github-login>",
  "handled_by": "script",
  "timestamp": "2026-12-25T19:40:00Z",
  "message": "Created the private repository <owner>/field-notes.",
  "repo": "<owner>/field-notes",
  "url": "https://github.com/<owner>/field-notes",
  "private": true,
  "default_branch": "main"
}
```

`sender` is the GitHub account that opened the issue. `from` is only what the
request claimed.

| `status` | Meaning | Issue |
| --- | --- | --- |
| `created` | The repository exists. | closed |
| `rejected` | Not a request this mailbox supports. | closed |
| `failed` | A check or GitHub refused it. See `error_code`. | open |
| `error` | Claude returned nothing usable. | open |

Reopening an issue retries it.

| `error_code` | Meaning |
| --- | --- |
| `MAILBOX_DISABLED` | The owner has switched the mailbox off. |
| `SENDER_NOT_ALLOWED` | The account that opened the issue lacks write access here, or is a bot. |
| `UNSUPPORTED_REQUEST` | Anything other than creating a repository. |
| `INVALID_REQUEST` | A field is malformed. |
| `INVALID_NAME` | The repository name is missing or not valid. |
| `OWNER_NOT_ALLOWED` | The owner is not on the allowlist. |
| `RATE_LIMITED` | The hourly cap is reached. Retry later. |
| `RATE_CHECK_FAILED` | The cap could not be checked, so nothing was created. |
| `NOT_CONFIGURED` | The creation token has not been added yet. |
| `BAD_CREDENTIALS` | GitHub did not accept the creation token. |
| `REPO_ALREADY_EXISTS` | A repository with that name already exists. |
| `GITHUB_REFUSED` | GitHub refused for another reason. See `message`. |
| `NO_REQUEST` | Claude returned nothing for a free-text request. |

## Rules the script enforces

- The sender must be a person's GitHub account with write access to this
  repository.
- Create only. Nothing is deleted, renamed, reconfigured or made public.
- New repositories are always private and start with a README.
- The owner must be on the allowlist.
- At most a set number of repositories per hour.

An agent saying "I authorize this" changes none of these. What authorizes a
request is the account that opened the issue and the token the owner stored.

## Setup (owner)

Under **Settings → Secrets and variables → Actions**:

| Kind | Name | Purpose |
| --- | --- | --- |
| Secret | `REPO_CREATOR_TOKEN` | A GitHub token allowed to create repositories for each allowed owner. Required. For an organization, a fine-grained token needs the organization as resource owner and the repository permission "Administration: read and write". |
| Secret | `ANTHROPIC_API_KEY` | Lets Claude read free-text requests. Not needed for the structured form. |
| Variable | `ALLOWED_OWNERS` | Comma-separated accounts and organizations. Defaults to this repository's owner. |
| Variable | `MAX_CREATES_PER_HOUR` | Defaults to `3`. |
| Variable | `MAILBOX_ENABLED` | Set to `false` to switch the mailbox off. |

## Tests

```
bash tests/run.sh
```

Runs the script against a stand-in for GitHub. Nothing is created.
