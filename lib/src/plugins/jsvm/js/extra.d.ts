
// -------------------------------------------------------------------
// PocketDox
//
// Hooks, routes, cron jobs and migrations can be async functions, and every call that waits (a query, a save,
// $http.send, $os.cmd(...).run...) only stops its own script.
// -------------------------------------------------------------------

/**
 * Runs the function next to the current script and gives a promise of its result.
 *
 * ```js
 * const [a, b] = await Promise.all([
 *     go(() => $http.send({ url: "https://example.com/a" })),
 *     go(() => $http.send({ url: "https://example.com/b" })),
 * ])
 * ```
 *
 * @group PocketDox
 */
declare function go<T>(fn: () => T | Promise<T>): Promise<T>;

/**
 * The functions that the Dart program has added with `app.native(name, function)`.
 *
 * @group PocketDox
 */
declare const $native: Record<string, (...args: any[]) => any>;

declare namespace $http {
  /** Like send(), but it does not wait and gives a promise of the response. */
  function sendAsync(config: Parameters<typeof $http.send>[0]): Promise<ReturnType<typeof $http.send>>;
}

interface SocketDestination {
  readonly local: SocketDestination
  of(path: string): SocketDestination
  to(room: string | string[]): SocketDestination
  toSocket(id: string): SocketDestination
  toUser(id: string, collection?: string): SocketDestination
  toUsers(ids: string[], collection?: string): SocketDestination
  except(room: string): SocketDestination
  exceptUser(id: string, collection?: string): SocketDestination
  send(frame: string | Uint8Array): void
  emit(event: string, data?: unknown): void
}
interface SocketClient extends SocketDestination {
  readonly id: string
  readonly userId: string
  readonly collection: string
  readonly collectionId: string
  readonly remoteAddress: string
  readonly data: unknown
  readonly broadcast: SocketDestination
  join(room: string | string[]): void
  leave(room: string | string[]): void
  leaveAll(): void
  inRoom(room: string): boolean
  send(frame: string | Uint8Array): number
  sendText(text: string): number
  sendBinary(bytes: Uint8Array): number
  getBufferedAmount(): number
  cork(callback: () => void): void
  close(code?: number, reason?: string): void
  terminate(): void
}
interface SocketRoute {
  upgrade?(e: core.RequestEvent): unknown
  open?(ws: SocketClient): void
  message?(ws: SocketClient, frame: string | Uint8Array): void
  events?: Record<string, (ws: SocketClient, data: unknown) => void>
  close?(ws: SocketClient, code: number, reason: string): void
}
/**
 * Adds a WebSocket route. With `events` a text message has to be `["name", data]`.
 *
 * ```js
 * routerAddWS("/ws/chat", {
 *     open(ws) { ws.join("chat") },
 *     events: { chat(ws, text) { ws.to("chat").emit("chat", text) } },
 * }, $apis.requireAuth())
 * ```
 *
 * @group PocketDox
 */
declare function routerAddWS(path: string, route: SocketRoute, ...middlewares: Array<((e: core.RequestEvent) => void) | Middleware | hook.Handler<core.RequestEvent | undefined>>): void
declare namespace core {
  interface App {
    /** The WebSocket connections of all routes and isolates. */
    ws(): SocketDestination
  }
}
