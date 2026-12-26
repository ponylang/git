# Examples

Each directory contains a Pony program that uses the Git library. See the [library README](../README.md) for the HTTPS build commands. Run `make build-examples` to compile the update example.

## [fetch](fetch/)

Reads one file over HTTPS with `Server.fetch` at depth one. It writes the file bytes to standard output. Start here if you're new to the library.

## [update](update/)

Reads a local repository with `OpenRepository` or a saved pack with `ReadPack`. It uses saved messages to fetch branches and tags together, prepare edits and create a new documentation branch. The `create` command takes a full branch name followed by pairs of repository paths and local source filenames. The `export` command grants the required file permissions and `limited-export` shows what happens without `FileChmod`.
