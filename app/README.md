# Near Share app

The Flutter app for [Near Share](../README.md). See the main README for what it does and how to build it.

- `lib/features/`: one folder per screen
- `lib/core/`: the engine connection, platform code and design system
- `rust/`: the bridge to the Rust engine
- `test/`: widget tests
- `tool/`: renders the README screenshots

After changing the Rust API in `rust/src/api`, regenerate the bridge from the repository root:

```bash
./scripts/codegen.sh
```
