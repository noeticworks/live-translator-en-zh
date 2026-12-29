<!-- Pull request for a new speech provider adapter. Read PROVIDERS.md first. Delete nothing; write "none" or "not tried" where that is the answer. -->

## Provider

- Provider and service:
- Models used for each stage (recognizer / translator / voice, or one speech-to-speech model):
- Public API documentation you worked from (links):
- Regions or accounts the service needs:

## What the adapter does

- [ ] Returns a recognizer, a translator and a voice through `liveStages()` (a text-only adapter returns `SilentVoice`)
- [ ] Hears English and Mandarin and translates both ways
- [ ] Uses `WireHttp` / `SocketOpener` from `app/lib/providers/transport.dart` for every request
- [ ] Sends the key only to this provider; no telemetry, no other host
- [ ] Reports a refused key or account as a `Refusal`
- [ ] The new key is in `Keys.secretValues`, so that it is removed from logs

## Registration

- [ ] `EngineChoice`, `EngineChoiceMeta.fromId` and `EngineKeys.hasKeyFor` in `app/lib/config/settings.dart`
- [ ] `liveStages()` in `app/lib/providers/call_stages.dart`
- [ ] Key field in `app/lib/config/keys.dart` and its row in `app/lib/ui/keys_tab.dart`

## Size

- Issue in which the size was raised with the maintainer: #
- Lines added to `app/lib` (and of those, to `app/lib/ui/`):
- Largest adapter file (limit 400 lines):
- [ ] I did not raise `libLimit` in `app/test/size_test.dart` (the maintainer decides that), or the maintainer asked me to in the issue above

## Tests

- [ ] Tests use the fakes in `app/test/fakes/`; no test reaches a server
- [ ] Fixtures are recorded answers with every key, account id and personal text removed
- Output of `flutter analyze --no-pub` (last lines):
- Output of `flutter test --no-pub` (last lines):
- [ ] Every test passes, or the only failure is `lib is within rule 7's limit` in `app/test/size_test.dart` while the limit is still open in the issue above

## Prices

- [ ] Prices are given only where the provider bills in CNY; every other model is `ModelPrice('model-id')` without a price

## What was tried, honestly

- Tried with (fixtures only / synthetic clips / real conversations, how many, how long):
- Not tried:
- Known problems:
- Status line proposed for the README (an adapter run only against fixtures or synthetic clips is listed as experimental):

## Rights

- [ ] This is my own work, or the code I reuse is named here with a licence that allows MIT redistribution:
- [ ] No vendor SDK binary and no new native dependency (or agreed beforehand in issue # )
- [ ] No key, account id, recording of a real person or private transcript anywhere in this change
