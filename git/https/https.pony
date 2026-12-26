"""
Use Server to discover refs, fetch one snapshot or a repository and push
an update over HTTPS.
Supply TCPConnectAuth and a trusted endpoint. For Basic authentication pass
a Basic value to Server. Only give the resulting Server to code that can use
those credentials. The adapter uses the standard library HTTP and TLS client.
Select a TLS backend when compiling the application.
"""
