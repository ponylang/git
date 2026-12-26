# git

Keep the library in pure Pony. Use Git only as an independent implementation in integration tests. Keep reusable codecs independent of Git so we can extract them later.

Run `make test config=debug`, `make integration config=debug` and `make lint`. Integration tests require Git and Python 3.
