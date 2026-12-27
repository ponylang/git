"""
Use Server to discover refs, fetch one snapshot or a repository and push
an update over HTTPS. Use Server.fetch_commit for a specific commit ID.
Use Server.fetch_pack or Server.fetch_commit_pack to save a single
revision for ReadPack. Both default to depth one.
Use Server.discover_for_fetch to select a name from one listing.
Use AdvertisedRefs.head_target to read the symbolic HEAD target.
AdvertisedRefs.fetch_pack requests the ID from that listing. The
listing retains the server and grants repeated fetch access.
Use Server.fetch_commits to request several commit IDs together.
Use Server.fetch_bundle to save the refs and pack for offline use with
ReadBundle. Use Server.refresh_private_bundle only for a complete
private cache from the same trusted server, repository and access scope.
It can send old commit IDs to the server and retain deleted history.

Supply TCPConnectAuth and a trusted endpoint. For Basic authentication pass
a Basic value to Server. Only give the resulting Server to code that can use
those credentials. The adapter uses the standard library HTTP and TLS client.
Select a TLS backend when compiling the application.
"""
