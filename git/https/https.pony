"""
Use [Server](git-https-Server.md) to fetch and push over HTTPS.
Supply TCPConnectAuth and a trusted repository endpoint. Select a TLS
backend when you compile. For Basic authentication, pass a Basic value
to Server. Only share that server with code that can use those credentials.

* [Fetch a snapshot](git-guide-https.md) with `Server.fetch` for a ref
  or `Server.fetch_commit` for an exact commit. Use `Server.fetch_all`
  when you need the advertised branches and tags together.
* [Save a pack or bundle](git-guide-offline.md) to work offline.
  Only reuse a private cache with the same trusted repository and access
  scope. A refresh can send old commit IDs and retain deleted history.
* [Update a branch](git-guide-branches.md) or
  [publish a tag](git-guide-publishing.md#publishing-a-version-tag).
  If you lose the reply,
  [check the outcome](git-guide-retries.md#retrying-a-push)
  before you retry.
"""
