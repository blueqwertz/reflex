# Fixtures

Synthetic provider exchanges for the adapter tests. They follow the documented wire formats:

- `jev/`: TypeSafe `POST /v1/systemone`, built from the field definitions and examples of
  `https://api.typesafe.ai/openapi.json` as read on 2026-12-15. Not recorded from the live API:
  no API key is used on the build machine. Re-record with `reflex-smoke jev --record <dir>` on
  the Mac and compare.
- `claude/`: Anthropic Messages API responses with a `tool_use` block, in the documented shape.

No real API keys, ever. Test keys are the literal `test-key`.
