# Examples

See the [library README](../README.md) for the HTTPS build commands and use `make build-examples` for `update`. Run `fetch` and `update` in a private directory on Unix for binary output. Both examples write bundles to `saved/repo.bundle` and fail to save if `saved` already exists.

## [fetch](fetch/)

Reads one file over HTTPS at depth one with `Server.fetch` for a ref or `Server.fetch_commit` for `--commit HEX`. With `--bundle` in place of the ref and path, the example saves a Git version 2 bundle with `Server.fetch_bundle`. With `--refresh`, it checks a trusted `repo.bundle` and prints `unchanged` or the new file path. Start here if you're new to the library.

## [update](update/)

Reads local repositories with `OpenRepository` and prepares binary requests from saved messages, including `pin-want HEX` for a locked revision. Use [`want-refresh`](../README.md#refreshing-a-saved-bundle) to check a trusted bundle and `bundle` to save a combined fetch for offline reads and export, then [list new paths](../README.md#finding-paths-added-by-a-commit) with `bundle-added`. For [site publication](../README.md#publishing-a-generated-site), reject arguments that start with `--pony` before launch. Give `create` (`CreateBranch`), `replace` or `shallow-replace` (`Snapshot.replace_all_files`) a full branch name followed by the complete set of repository paths paired with local filenames. Both `replace` and `shallow-replace` exit with status 2 for an unchanged site.

## [retry](retry/)

Appends one entry and pushes the commit over HTTPS to a [test repository](../README.md#concurrent-edits-to-one-file). After a rejection it reads the file again and recomputes the change with `Snapshot.edit`. After a lost reply it checks the proposed commit with `Snapshot.includes` and stops.
