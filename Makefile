# Havada — kapılar ve paketleme. Mantık scripts/ altında (macOS make 3.81 .SHELLFLAGS'i yok sayar).
.PHONY: olc qa app test run-komutu

olc:   ## ≤30 sn: sözdizimi + kural sayaçları
	@bash scripts/olc.sh

qa:    ## tam kapı: build + test + .app + imza
	@bash scripts/qa.sh

test:
	@swift test

app:   ## build/Havada.app üretir ve sabit kimlikle imzalar
	@bash scripts/bundle.sh

run-komutu: ## uygulamayı açan komutu basar
	@echo 'open "$(CURDIR)/build/Havada.app"'
