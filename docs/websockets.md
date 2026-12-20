# WebSockets

PocketBase has no WebSockets. PocketDox has two kinds: the changes of records, and routes for your own messages. The SDKs
of PocketBase still use `/api/realtime` (SSE), which works as before.

## Changes of records

`/api/realtime/ws` sends what `/api/realtime` sends. It has the same topics, access rules and `onRealtime...` hooks.
All messages are the JSON text `["name", data]`.

```
// in the browser
const socket = new WebSocket("ws://127.0.0.1:8090/api/realtime/ws")
socket.onopen = () => socket.send(JSON.stringify(["subscribe", {
    subscriptions: ["messages/*", "users/RECORD_ID"],
    token: pb.authStore.token, // only for a login
}]))
socket.onmessage = (e) => {
    const [name, data] = JSON.parse(e.data)
    if (name === "messages/*") console.log(data.action, data.record)
}
```

| Message of the server | When |
| --- | --- |
| `["PB_CONNECT", {"clientId": "..."}]` | first, after the connection is open |
| `["subscribed", ["messages/*"]]` | the subscriptions are set |
| `["error", {"status": 403, "message": "...", "data": {}}]` | they are not set, the old ones stay |
| `["messages/*", {"action": "create", "record": {...}}]` | a record has changed |

- Each `subscribe` replaces all subscriptions. An empty list removes them.
- A topic can have options, as in the SDK: `messages/*?options=` and the encoded JSON `{"query": {"filter": "..."}}`.
- The login stays for the next `subscribe` without a token. It can not change to another account. It ends with a new
  password, then the connection is a guest.
- `subscribe` counts for the rate limit of `POST /api/realtime`.
- Like SSE, a connection ends after 5 minutes without a message to the client, and after 30 minutes at most. The code
  is 1001. Connect and subscribe again then. `onRealtimeConnectRequest` can change both times.

## Your own routes

These routes are for your own messages, and their API is the one of the [Fanom2813 fork of PocketBun](https://github.com/Fanom2813/pocketbun).

```js
// pb_hooks/chat.pb.js
routerAddWS("/ws/lobby", {
    open(ws) {
        ws.join("lobby")
        ws.emit("ready", ws.id)
    },
    events: {
        chat(ws, text) {
            if (typeof text !== "string" || text.length > 500) return
            ws.to("lobby").emit("chat", text)
        },
    },
    close(ws, code, reason) {},
})
```

```
// in the browser
const socket = new WebSocket("ws://127.0.0.1:8090/ws/lobby")
socket.onmessage = (e) => console.log(JSON.parse(e.data))
socket.onopen = () => socket.send(JSON.stringify(["chat", "Hello"]))
```

With `events`, a text message has to be `["name", data]`. Without them, `message(ws, frame)` gets every message: a
string, or a `Uint8Array` for binary ones. The handlers of one connection run one after the other.

## Who gets a message

| Call | Gets it |
| --- | --- |
| `ws.send(frame)`, `ws.emit(name, data)` | this connection |
| `ws.broadcast.emit(...)` | everybody else |
| `ws.to("room").emit(...)` | the room, without this connection |
| `$app.ws().emit(...)` | everybody |
| `$app.ws().of("/ws/lobby")` | the connections of one route |
| `$app.ws().to(["a", "b"]).except("c")` | the rooms a and b, once each, without c |
| `$app.ws().toUser(id)`, `.toUsers(ids, "customers")` | all connections of the accounts |
| `$app.ws().toSocket(id)` | one connection |
| `$app.ws().local` | only the ones of this thread |

`ws.join()`, `ws.leave()`, `ws.leaveAll()` and `ws.inRoom()` are for the rooms. Check in your code who can join one.
All threads of the server take part. There is no receipt, and nothing is sent again.

## Accounts

Middlewares go after the handlers, for example `$apis.requireAuth()`. Browsers can not set the `Authorization` header
of a WebSocket, so they need another way, for example the query. That address can end up in logs, so only use a token
that is valid for a short time.

```js
routerAddWS("/ws/me", {
    open(ws) { ws.emit("hello", ws.userId) },
}, (e) => {
    const token = e.request.url.query().get("token")
    try {
        e.auth = $app.findAuthRecordByToken(token, "auth")
    } catch {
        throw new UnauthorizedError("A valid token is needed.")
    }
    e.request.header.set("Authorization", token) // closes the connection when the token ends
    return e.next()
})
```

A connection with an account is closed when its token ends, when the token key of the account changes (a new password)
and when the account is deleted. Access rules of collections are not checked for you.

`upgrade(e)` runs before the connection is accepted. What it returns is `ws.data`. Write a response or throw an error
to refuse the connection.

## Which websites can connect

This is for both kinds.

`--origins` decides it, like for CORS. **The default is `*`, so every website can open a connection.** With a list,
only those origins and the host of the server itself are accepted, and others get a 403. Programs that are not
browsers send no origin and are always accepted.

## Limits

- A message of a client can have 64 KiB. Up to 8 messages wait while a handler is busy, one more closes the connection.
- The program never sends the close codes 1012 to 1014: it sends 1001 in their place. The `close` handler still gets
  the real code.
- A changed hook file closes the connections of its routes, with 1001. Clients should connect again.
- There is no `drain` handler, and `getBufferedAmount()` is always 0. A client that does not read is disconnected when
  too much waits for it.
- Messages are not compressed.

## In Dart

```dart
app.onServe().bindFunc((ServeEvent e) {
  e.router.ws('/ws/echo', SocketRoute(message: (SocketClient ws, Object frame) => ws.send(frame)));
  return e.next();
});
```
