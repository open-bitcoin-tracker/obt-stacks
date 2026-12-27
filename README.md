# OBT Stacks

OBT Stacks is a free, open-source Bitcoin stack tracker from [Open Bitcoin Tracker](https://openbitcointracker.com). Enter holdings manually; the app does not hold funds, manage keys, or send transactions.

## Install

Download an APK from [GitHub Releases](https://github.com/open-bitcoin-tracker/obt-stacks/releases). Enable **Install unknown apps** for your browser or file manager if Android prompts you. To preserve existing app data, upgrade with an APK signed by the same distributor; uninstalling deletes local holdings. The app tells you when a newer APK is out; it never downloads or installs one by itself.

## Features

- Live BTC prices from Kraken, with configurable display update frequency and a full-screen price view.
- Named stacks with custom colors or images, reordering, and a combined portfolio total.
- Historical price and stack-value charts, bundled data for offline viewing, and future-value projections.
- Conversion between BTC, satoshis, and USD, EUR, GBP, AUD, CAD, CHF, or JPY.
- BTC or satoshi display, PIN or biometric stack lock, and a configurable background lock timeout.
- System, light, and dark appearance, with two light and two dark palettes.
- German, English, Spanish, French, Italian, Japanese, Portuguese, Russian, Turkish, and Vietnamese.

## Privacy and security

Holdings, settings, and stack images stay on your device. There are no accounts, cloud sync, analytics, or telemetry, and no public keys are required. Network requests fetch live prices and chart history from Kraken; bundled Bitcoin and exchange-rate history support offline charts. Builds from GitHub Releases also ask GitHub for the latest release at most every 12 hours after a successful check; the request carries nothing about you or your holdings. Links in the About screen open in your browser.

Enabling stack lock encrypts holdings with AES-256-GCM. PIN protection uses Argon2id; biometric access uses Android Keystore. Holdings are stored unencrypted when lock is disabled. Android backup is disabled.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup, checks, and builds. Report bugs and suggest features in [GitHub Issues](https://github.com/open-bitcoin-tracker/obt-stacks/issues).

## License

[MIT](LICENSE).
