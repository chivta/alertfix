PREFIX := $(HOME)/.local/share/alertfix
CONFIG := $(HOME)/.config/alertfix

.PHONY: install

install:
	install -Dm755 -t $(PREFIX) alertfix fix-alert
	install -Dm644 -t $(PREFIX) hooks.yaml
	install -Dm644 -t $(HOME)/.config/systemd/user alertfix.service
	test -e $(CONFIG)/env || install -Dm600 env.example $(CONFIG)/env
	systemctl --user daemon-reload
	systemctl --user enable alertfix
	systemctl --user restart alertfix
