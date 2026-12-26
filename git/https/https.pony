"""
Use Server to discover refs, fetch one snapshot or a repository and push
an update over HTTPS. Use Server.fetch_commit for a specific commit ID.
Use Server.fetch_commits to request several commit IDs together.
Use Server.fetch_bundle to save the refs and pack for offline use with
ReadBundle.

Supply TCPConnectAuth and a trusted endpoint. For Basic authentication pass
a Basic value to Server. Only give the resulting Server to code that can use
those credentials. The adapter uses the standard library HTTP and TLS client.
Select a TLS backend when compiling the application.
"""
