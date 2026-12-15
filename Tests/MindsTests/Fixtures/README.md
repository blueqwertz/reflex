# Fixtures

Synthetic provider exchanges for the adapter tests. They follow the documented wire formats:

- `jev/`: TypeSafe `POST /v1/systemone`, built from the field definitions and examples of
  `https://api.typesafe.ai/openapi.json` as read on 2026-12-15. Not recorded from the live API:
  no API key is used on the build machine. Re-record with `reflex-smoke jev --record <dir>` on
  the Mac and compare.
- `claude/`: Anthropic Messages API responses (`tool_use`, text only, `refusal`, error bodies) in
  the documented shape, synthetic as well. The thinking block carries a fake signature.

No real API keys, ever. Test keys are the literal `test-key`.
