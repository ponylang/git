# Examples

See the [library README](../README.md) for the HTTPS build commands and use `make build-examples` to compile the update example. Run `fetch` and `update` in a private working directory. Both bundle commands create `saved/repo.bundle` and fail if `saved` already exists.

## [fetch](fetch/)

Reads one file over HTTPS at depth one with `Server.fetch` for a ref or `Server.fetch_commit` for `--commit HEX`. With `--bundle` in place of the ref and path, the example saves a Git version 2 bundle with `Server.fetch_bundle`. Use Unix to write binary data to standard output. Start here if you're new to the library.

## [update](update/)

Reads local repositories with `OpenRepository` and prepares binary requests on Unix from saved messages. Send the output of `pin-want HEX` to Git, save the reply as `response` and run `pin-read HEX PATH` with the original `upload.refs`. Use `bundle` to save a combined fetch for offline reads and export, then [list new paths](../README.md#finding-paths-added-by-a-commit) with `bundle-added`. Give `create` (`CreateBranch`) or `replace` (`Snapshot.replace_all_files`) a full branch name and the complete set of repository paths paired with local filenames.

## [retry](retry/)

Appends one entry and pushes the commit over HTTPS to a [test repository](../README.md#concurrent-edits-to-one-file). After a rejection it reads the file again and recomputes the change with `Snapshot.edit`. After a lost reply it checks the proposed commit with `Snapshot.includes` and stops.
