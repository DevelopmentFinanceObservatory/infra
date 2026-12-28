# Rehearsal copy

`copy.sh` puts an environment's saved data into `v2-fin-observatory`, so that the conversion to v2 can be rehearsed on real records. It restores the newest daily backup into a server of its own, removes sessions and secrets, copies the saved files, and deletes the whole copy at the end. The source is read and never written: no new backup, no export job, and no setting changes there.

## Limits

- One copy costs at most $300 and exists for at most 30 days. The server is `db-custom-2-7680` in `europe-west1`, about $100 a month at Google's published US rate, plus storage. Read `plan` before `restore`: the disk and the files are what can raise the cost.
- Every copy of production needs the owner's approval. `APPROVED_PRODUCTION_COPY=yes` records that the operator has it.
- Only people and service accounts on production's access list may read the copy. The server has no public address, and its network endpoint admits the v2 project alone.
- The copy has no email, sign-in or API key of its own. No service sends messages from it.

## What is kept and what is removed

| Kept                                                              | Removed (`scrub.sql`)                                                                                                     |
| ----------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------- |
| Accounts, with names and email addresses                          | Sign-in sessions, sign-in codes, access, refresh and id tokens, password hashes                                           |
| API key records, with their names and limits                      | The stored hash of each key, so no key works                                                                              |
| Studio conversations and the questions people asked               | Write tokens of charts, pages and shares, in their own tables and wherever a conversation or a message quotes one          |
| Datasets, versions, shares, pages, Library entries, votes, events | The day's salt behind visitor keys, and the per-address call counters                                                     |
| Saved files: kept versions, working versions, the assistant's frames | The restored database passwords, each replaced by a random one that nobody holds                                       |

`check.sql` then searches every column of every table for a token or a key, and names any column called a token, secret, password or salt that still holds a value. The files are copied only after it passes.

## Order

Run the trial on v2's own data first. It proves that the restore crosses regions, that an administrator can edit the restored tables, and that the deletion leaves nothing, with no production data involved.

```sh
export SOURCE=v2          # then SOURCE=production APPROVED_PRODUCTION_COPY=yes
./copy.sh plan            # sizes and the backup to use; stop if the cost would pass the limit
./copy.sh restore
./copy.sh scrub
./copy.sh check           # every line must read ["everything","checked",...] and nothing more
./copy.sh readers         # compare with production's access list, and stop on a name it lacks
./copy.sh files
./copy.sh delete          # at the end of the rehearsal, and within 30 days
```

Between `restore` and `check` the server holds the source's sessions and secrets, so run the three together. When `scrub` or `check` fails and cannot be put right at once, run `delete`.

The operator needs `roles/cloudsql.viewer` and `roles/storage.objectViewer` on the source project, `cloudsql.backupRuns.get` there, and `roles/cloudsql.admin` and `roles/storage.admin` on `v2-fin-observatory`. The bucket copies delete their objects after 29 days by themselves. The server has no such timer, so set a reminder for its deletion date when it is made.

A migration that adds a credential column needs a line in `scrub.sql`. `check.sql` fails on a column it does not know.
