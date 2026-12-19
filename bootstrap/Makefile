SHELL := /bin/bash

OS := $(shell uname -s)
REPO_ROOT := $(abspath $(CURDIR)/..)
MISE_CONFIG := $(REPO_ROOT)/home/private_dot_config/mise/config.toml

ifeq ($(OS),Darwin)
MAIN := macos/main.sh
else ifeq ($(OS),Linux)
MAIN := linux/main.sh
endif

.PHONY: full standard minimal verify

full standard minimal:
	$(if $(MAIN),,$(error Unsupported OS: $(OS)))
	bash $(MAIN) --plan $@

verify:
	chezmoi verify --exclude=scripts || { chezmoi status --exclude=scripts; exit 1; }
	MISE_GLOBAL_CONFIG_FILE="$(MISE_CONFIG)" mise bootstrap status -C / --missing
