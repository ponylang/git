config ?= release
PONYC ?= ponyc
BUILD_DIR := build/$(config)
SOURCES := $(wildcard git/*.pony)

ifeq ($(config),debug)
  FLAGS := --debug --thin-lto
else ifneq ($(config),release)
  $(error Unknown configuration "$(config)")
endif

test: unit-tests build-examples

unit-tests: $(BUILD_DIR)/git
	$< --sequential

build-examples: $(BUILD_DIR)/update

integration: $(BUILD_DIR)/update
	python3 -B integration/roundtrip.py $<

$(BUILD_DIR)/git: $(SOURCES) Makefile
	mkdir -p $(BUILD_DIR)
	$(PONYC) $(FLAGS) -o $(BUILD_DIR) git

$(BUILD_DIR)/update: $(SOURCES) $(wildcard examples/*.pony) $(wildcard examples/update/*.pony) Makefile
	mkdir -p $(BUILD_DIR)
	$(PONYC) $(FLAGS) --checktree -p . -o $(BUILD_DIR) examples/update

docs:
	# Import the optional module in a copy so both packages share one site.
	mkdir -p build/doc-source
	cp -R git build/doc-source/
	echo 'use "./https"' > build/doc-source/git/_modules.pony
	pony-doc --output build build/doc-source/git
	# Publication requires the git- prefix and a place in the module navigation.
	cp guides/git-guide-*.md build/git-docs/docs/
	grep -q 'git--index.md' build/git-docs/mkdocs.yml
	sed '/git--index.md/r guides/nav.yml' build/git-docs/mkdocs.yml > build/nav.yml
	mv build/nav.yml build/git-docs/mkdocs.yml

lint:
	pony-lint .
	pony-lint git/https

clean:
	rm -rf $(BUILD_DIR)

realclean:
	rm -rf build

all: test

.PHONY: all test unit-tests build-examples integration docs lint clean realclean

ssl ?= openssl_3.0.x
SSL := -D$(ssl)
HTTPS_DIR := $(BUILD_DIR)/$(ssl)
HTTPS := $(wildcard git/https/*.pony) $(SOURCES) Makefile

.PHONY: https-test https-example

https-test: $(HTTPS_DIR)/https $(HTTPS_DIR)/client https-example
	$(HTTPS_DIR)/https --sequential
	python3 -B integration/https.py $(HTTPS_DIR)/client $(HTTPS_DIR)/retry

https-example: $(HTTPS_DIR)/fetch $(HTTPS_DIR)/retry

$(HTTPS_DIR)/client: $(HTTPS) $(wildcard integration/client/*.pony) $(wildcard examples/*.pony) $(wildcard examples/fetch/*.pony)
	mkdir -p $(HTTPS_DIR)
	$(PONYC) $(FLAGS) $(SSL) -o $(HTTPS_DIR) integration/client

$(HTTPS_DIR)/fetch: $(HTTPS) $(wildcard examples/*.pony) $(wildcard examples/fetch/*.pony)
	mkdir -p $(HTTPS_DIR)
	$(PONYC) $(FLAGS) $(SSL) -o $(HTTPS_DIR) examples/fetch

$(HTTPS_DIR)/https: $(HTTPS)
	mkdir -p $(HTTPS_DIR)
	$(PONYC) $(FLAGS) $(SSL) -o $(HTTPS_DIR) git/https

$(HTTPS_DIR)/retry: $(HTTPS) $(wildcard examples/*.pony) $(wildcard examples/retry/*.pony)
	mkdir -p $(HTTPS_DIR)
	$(PONYC) $(FLAGS) $(SSL) -o $(HTTPS_DIR) examples/retry
