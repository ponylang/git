"""
Push a commit over HTTPS. Use --push to append an entry to an existing
file. Use --push-version to replace VERSION if its bytes still match the
event commit. If the branch already has the requested bytes, the command
prints unchanged and stops. Use --push-notes to append notes to
next-release.md and delete the selected files in one commit. The example
creates next-release.md if absent. Use --push-remove-notes to remove
selected notes only if their bytes and modes still match the event commit.
This operation leaves the draft alone. Use --push-rotate to archive the
draft only if it still matches the draft that the publishing job read. The
example recomputes the edit after rejection and checks the branch after a
lost reply.
"""
