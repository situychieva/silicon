# PackCheck vision proxy (v1 public beta)

There is nothing to deploy here for v0. The [private demo](../../README.md#private-demo-key) calls OpenAI directly from the developer's iPhone.

Before public distribution, replace the direct [`VisionClient`](../../README.md#vision-client) implementation with a proxy adapter. A stateless HTTPS function will handle frame, label and menu requests, hold the OpenAI key in server-side secrets and enforce access, rate and upload limits.

The [Flutter app](../../docs/mobile-plan.md) owns on-device receipt reading, the catalog, session, counting, corrections and verification. The old REST service and packing WebSocket drafts are archived.
