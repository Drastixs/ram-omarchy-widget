PREFIX ?= $(HOME)/.local
CFLAGS ?= -O2 -Wall -Wextra

ramtop/ramtop: ramtop/ramtop.c
	$(CC) $(CFLAGS) -o $@ $<

install: ramtop/ramtop
	install -Dm755 ramtop/ramtop $(PREFIX)/bin/ramtop

test: ramtop/ramtop
	node --test tests/model.test.js
	tests/ramtop-smoke.sh ramtop/ramtop

clean:
	rm -f ramtop/ramtop

.PHONY: install test clean
