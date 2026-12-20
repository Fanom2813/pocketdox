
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

declare namespace mailer {
  interface Message {
    /** For the answers. */
    replyTo: Array<mail.Address>
    /** For the reports of Resend, Mailgun and Postmark. */
    tags: string[]
    /** For the reports of SES, Resend, Mailgun and Postmark. */
    metadata: Record<string, string>
  }
}

declare namespace $mails {
  /**
   * A mailer that sends with a mail service, through the transports of Dox.
   *
   * ```js
   * onMailerSend((e) => {
   *     e.mailer = $mails.transport("resend", { apiKey: $os.getenv("RESEND_API_KEY") })
   *     return e.next()
   * })
   * ```
   */
  function transport(name: "resend", options: { apiKey: string, endpoint?: string }): mailer.Mailer
  function transport(name: "ses", options: { key: string, secret: string, sessionToken?: string, region?: string, configurationSet?: string, endpoint?: string }): mailer.Mailer
  function transport(name: "mailgun", options: { apiKey: string, domain: string, region?: "us" | "eu", endpoint?: string }): mailer.Mailer
  function transport(name: "postmark", options: { serverToken: string, messageStream?: string, endpoint?: string }): mailer.Mailer
  function transport(name: "azure", options: { endpoint: string, accessKey: string }): mailer.Mailer
  function transport(name: "cloudflare", options: { accountId: string, apiToken: string, endpoint?: string }): mailer.Mailer
  function transport(name: "smtp", options: { host: string, port?: number, username?: string, password?: string, encryption?: "none" | "starttls" | "tls", auth?: "plain" | "login" | "xoauth2", localDomain?: string }): mailer.Mailer
}

declare namespace cron {
  interface Cron {
    /** Adds a task of the Dox scheduler: `$app.cron().call("report", () => {...}).weekdays().dailyAt("08:00")`. */
    call(name: string, handler: () => void | Promise<void>): ScheduledTask
    /** Adds a task that runs a program. No shell is used. */
    exec(executable: string, args?: string[], name?: string): ScheduledTask
    /** Adds a task that runs `dox <command> <args>`. */
    command(command: string, args?: string[], name?: string): ScheduledTask
  }
  /** A task of the Dox scheduler. Times are `HH:mm`, days go from 1 (Monday) to 7 (Sunday). */
  interface ScheduledTask {
    readonly name: string
    nextRun(): time.Time | null
    /** Any 5 field cron expression. A day of the month and a day of the week join with OR here. */
    cron(expression: string): ScheduledTask
    everySecond(): ScheduledTask
    everyTwoSeconds(): ScheduledTask
    everyFiveSeconds(): ScheduledTask
    everyTenSeconds(): ScheduledTask
    everyFifteenSeconds(): ScheduledTask
    everyTwentySeconds(): ScheduledTask
    everyThirtySeconds(): ScheduledTask
    everyMinute(): ScheduledTask
    everyTwoMinutes(): ScheduledTask
    everyThreeMinutes(): ScheduledTask
    everyFourMinutes(): ScheduledTask
    everyFiveMinutes(): ScheduledTask
    everyTenMinutes(): ScheduledTask
    everyFifteenMinutes(): ScheduledTask
    everyThirtyMinutes(): ScheduledTask
    hourly(): ScheduledTask
    daily(): ScheduledTask
    weekly(): ScheduledTask
    monthly(): ScheduledTask
    quarterly(): ScheduledTask
    yearly(): ScheduledTask
    weekdays(): ScheduledTask
    weekends(): ScheduledTask
    mondays(): ScheduledTask
    tuesdays(): ScheduledTask
    wednesdays(): ScheduledTask
    thursdays(): ScheduledTask
    fridays(): ScheduledTask
    saturdays(): ScheduledTask
    sundays(): ScheduledTask
    onOneServer(): ScheduledTask
    onEveryServer(): ScheduledTask
    hourlyAt(minute: number): ScheduledTask
    everyTwoHours(minute?: number): ScheduledTask
    everyThreeHours(minute?: number): ScheduledTask
    everyFourHours(minute?: number): ScheduledTask
    everySixHours(minute?: number): ScheduledTask
    everyOddHour(minute?: number): ScheduledTask
    dailyAt(time: string): ScheduledTask
    at(time: string): ScheduledTask
    twiceDaily(first?: number, second?: number): ScheduledTask
    twiceDailyAt(first?: number, second?: number, minute?: number): ScheduledTask
    weeklyOn(day: number, time?: string): ScheduledTask
    monthlyOn(day: number, time?: string): ScheduledTask
    twiceMonthly(first?: number, second?: number, time?: string): ScheduledTask
    lastDayOfMonth(time?: string): ScheduledTask
    quarterlyOn(day?: number, time?: string): ScheduledTask
    yearlyOn(month?: number, day?: number, time?: string): ScheduledTask
    days(days: number[]): ScheduledTask
    timezone(name: string): ScheduledTask
    between(start: string, end: string): ScheduledTask
    unlessBetween(start: string, end: string): ScheduledTask
    environments(names: string[]): ScheduledTask
    when(filter: () => boolean | Promise<boolean>): ScheduledTask
    skip(filter: () => boolean | Promise<boolean>): ScheduledTask
    /** Skips a run while the last one still runs. The lock expires after 24 hours, or the given seconds. */
    withoutOverlapping(expiresAfterSeconds?: number): ScheduledTask
    /** A run that takes longer counts as failed. */
    timeout(seconds: number): ScheduledTask
    before(hook: () => void | Promise<void>): ScheduledTask
    after(hook: () => void | Promise<void>): ScheduledTask
    onSuccess(hook: () => void | Promise<void>): ScheduledTask
    onFailure(hook: (error: Error) => void | Promise<void>): ScheduledTask
    /** Only for exec() and command(). */
    sendOutputTo(path: string): ScheduledTask
    appendOutputTo(path: string): ScheduledTask
    onOutput(hook: (output: string) => void | Promise<void>): ScheduledTask
    pingBefore(url: string): ScheduledTask
    thenPing(url: string): ScheduledTask
    pingOnSuccess(url: string): ScheduledTask
    pingOnFailure(url: string): ScheduledTask
    pingBeforeIf(value: boolean, url: string): ScheduledTask
    thenPingIf(value: boolean, url: string): ScheduledTask
    pingOnSuccessIf(value: boolean, url: string): ScheduledTask
    pingOnFailureIf(value: boolean, url: string): ScheduledTask
  }
}

declare namespace template {
  interface Registry {
    /** Adds values that every template can use, as `{{ appName }}`. */
    addGlobals(values: { [key: string]: any }): Registry
    /** The template `pb_hooks/views/{name}.html`. It finds its layouts and components in the same folder. */
    view(name: string): Renderer
  }
}
