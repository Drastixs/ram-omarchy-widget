PREFIX ?= $(HOME)/.local
CFLAGS ?= -O2 -Wall -Wextra

ramtop/ramtop: ramtop/ramtop.c
	$(CC) $(CFLAGS) -o $@ $<

install: ramtop/ramtop
	install -Dm755 ramtop/ramtop $(PREFIX)/bin/ramtop

test: ramtop/ramtop
	node --test tests/model.test.js
	tests/ramtop-smoke.sh ramtop/ramtop

# Renders the panel offscreen with live data and saves screenshots. Needs
# quickshell and Omarchy, so it is not part of `make test`.
look: ramtop/ramtop
	tests/look.sh $(or $(OUT),/tmp/ram-widget-look) ramtop/ramtop

clean:
	rm -f ramtop/ramtop

.PHONY: install test look clean
