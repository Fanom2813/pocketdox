# Logs

`app.logger()` (`$app.logger()` in scripts) is the logger of PocketBase. Its logs are in the Dashboard and
`/api/logs`, with the level and retention of the settings. The `Logger` of Dox writes lines to the terminal, and other
packages can listen to it. While the server runs, each one also gets the logs of the other.

## The logs of PocketDox in Dox

Turn the logger of Dox on to get every log in the terminal, eg. as JSON lines for a log service:

```dart
PocketConfig(
  logger: const LoggerConfig(enabled: true, name: 'my-app'), // `prettyPrint: true` for colored text
  provider: PocketProvider(dataDir: 'pb_data'),
);
```

```json
{"timestamp":"...","status":"info","message":"GET /api/health","logger":{"name":"my-app"},"data":{"type":"request","status":200},"source":"pocketbase"}
```

`Logger.listen()` and `Logger.addContext()` work too, also when the logger is off. The `source` (the `tag` of a
listener) is `pocketbase`, and the attributes are in `data`.

- Tokens and passwords in URLs, and attributes with such names, are `[REDACTED]`. Other text goes out as it is.
- Only logs of at least the level in the settings arrive, and then the `level` of `LoggerConfig` counts.
- With a retention of 0 days nothing is saved, and requests are not logged at all.
- In dev mode PocketBase prints its logs itself, so with the logger of Dox on they are there twice.

## The logs of Dox in the Dashboard

```dart
Logger.info('invoice sent', <String, Object?>{'id': 5}, 'billing'); // in your own controller or job
```

This is now in the Dashboard, with `source: billing`, also when the logger of Dox is off. So are the errors of your own
controllers, which nothing showed before. The messages of Dox about the start and the stop of the server are not saved.
Do not log secrets: superusers can read all of it.
