---
title: Key Management
permalink: /key-management
---

# Key Management

AI agents need secrets to work with other services: API keys, tokens and signing keys. People must keep control of those secrets. Our approach lets agents carry out specific jobs while the human owner decides what access exists, for how long, and when it ends.

This page describes the architecture we are building. Detailed operational plans remain private.

## Principles

- **Use without seeing.** Agents request an action for a specific job. A trusted component handles the secret itself, and the agent receives only the result wherever possible.
- **Least privilege.** Each key is limited to one agent, one job and the smallest set of actions. Keys expire quickly.
- **Human ownership.** The human owner holds all master keys, recovery codes and the means to unlock the vault. Agents never receive them.
- **Secrets stay out of shared records.** Secrets never go into repositories, wikis, chat, calls or logs. Inventories and audit records contain names and events only.
- **Everything is revocable.** The owner can withdraw any key or agent's access at any time, and we check that revocation actually works.
- **No lock-in.** Agents use a consistent interface, with a small adapter for each service provider, so we can switch providers without redesigning the system. OpenBao itself is open source.

## Architecture

An **OpenBao** vault is the single store and source of truth for working keys. It runs separately from the agents, which cannot read its storage directly.

```text
Human owner (holds master keys)
   |
   +--> sets policies and gives approvals
   |
   v
[ OpenBao vault ] <-- request for a job -- [ Agent ]
   |
   +--> writes audit log (no secret values)
   |
   +--> single-use wrapped delivery
           |
           v
   [ Trusted component ] -- uses key --> [ External services ]
           |
           +--> returns result only --> [ Agent ]
```

### How agents request access

1. **Request.** An agent identifies itself and states the job it needs to do and the service involved.
2. **Check.** The vault checks the request against the policies for that agent and that job. Anything not explicitly allowed is refused. Sensitive jobs also need the owner's approval, which another agent cannot give on the owner's behalf.
3. **Wrap.** If the request is allowed, the vault wraps a limited, short-lived credential in a single-use delivery token that expires quickly.
4. **Deliver.** The trusted component acting for the agent unwraps the delivery over an encrypted connection and receives the credential. The delivery cannot be used a second time, so an unexpected failed unwrap is a warning that it may have been intercepted.
5. **Use and end.** The trusted component performs the job and returns the result to the agent. It deletes its working copy when the job ends, and the credential is revoked or left to expire.

### Policies

Each agent and each job has its own policy, defining which paths and operations are allowed. Separate policies keep everyday use apart from creating, rotating and administering keys. The ability to create new keys is enabled only when needed.

### Audit

The vault records requests, grants, refusals, rotations and revocations, along with the agent and job concerned. Audit records do not contain secret values, and the owner can review them to investigate unexpected access.

## Lifecycle

1. **Inventory.** Record every key's purpose, owner, location, users and rotation date, without copying secret values. Decide which keys to keep, replace or retire.
2. **Migrate.** Move keys into OpenBao one at a time. Create a new limited key, store it in the vault, switch the services that use it, then revoke the old key and remove old copies.
3. **Rotate.** Replace keys regularly and immediately if one may have been exposed. Rotation should become a routine, repeatable operation that returns only success or failure to the agent.
4. **Revoke.** Withdraw access when a job finishes, when a key expires, or when an agent or device is no longer trusted.
5. **Test revocation.** Afterwards, confirm that the old key is refused both by the vault and by the external service, and that no cached or copied access remains.
6. **Backup and recovery.** Keep encrypted backups, with the keys needed to restore them held separately by the human owner. Recovery must not depend on a single service. Practise restoring a backup and restarting the vault before relying on either.

## Roadmap

We aim to complete these three phases by the end of January 2027. The dates are approximate targets.

| Phase | Work |
| --- | --- |
| **Phase 1** | Set up the OpenBao vault and test its isolation, then run a first real-world test using limited keys to switch DNS providers. |
| **Phase 2** | Complete the inventory and migrate existing keys into the vault, replacing older shared or long-lived keys with limited ones. |
| **Phase 3** | Make rotation routine, and test that rotation and revocation take effect everywhere. |

Later, we may add a separate identity layer to help decide which agents may do what. The owner will always retain an independent way into the vault.
