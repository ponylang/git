# Examples

Each directory contains a Pony program that uses the Git library. See the [library README](../README.md) for the HTTPS build commands. Run `make build-examples` to compile the update example.

## [fetch](fetch/)

Reads one file over HTTPS with `Server.fetch` at depth one. It writes the file bytes to standard output. Start here if you're new to the library.

## [update](update/)

Reads local repositories with `OpenRepository` and uses saved messages to prepare push requests. The `export` command grants the required file permissions and `limited-export` shows what happens without `FileChmod`. Give `create` (`CreateBranch`) or `replace` (`Snapshot.replace_all_files`) a full branch name and the complete set of repository paths paired with local filenames. If the site is unchanged, `replace` writes no request to standard output and the caller skips the POST.
