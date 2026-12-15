import { Any, BinaryMessenger, EventChannel, EventSink, MethodCall, MethodCallHandler, MethodChannel, MethodResult, StreamHandler } from '@ohos/flutter_ohos'

export type Handler = (call: MethodCall) => Promise<Any>

export class Calls implements MethodCallHandler {
  private channel: MethodChannel
  private handle: Handler

  constructor(messenger: BinaryMessenger, name: string, handler: Handler) {
    this.channel = new MethodChannel(messenger, name)
    this.handle = handler
    this.channel.setMethodCallHandler(this)
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    this.handle(call).then((value: Any) => result.success(value ?? null))
      .catch((error: Error) => result.error('platform_error', call.method, null))
  }

  close(): void {
    this.channel.setMethodCallHandler(null)
  }
}

export class Events implements StreamHandler {
  private channel: EventChannel
  private sink?: EventSink
  private start?: () => void
  private stop?: () => void

  constructor(messenger: BinaryMessenger, name: string, start?: () => void, stop?: () => void) {
    this.channel = new EventChannel(messenger, name)
    this.start = start
    this.stop = stop
    this.channel.setStreamHandler(this)
  }

  onListen(args: Any, events: EventSink): void {
    this.sink = events
    this.start?.()
  }

  onCancel(args: Any): void {
    this.sink = undefined
    this.stop?.()
  }

  get listening(): boolean {
    return this.sink !== undefined
  }

  send(value: Any): void {
    this.sink?.success(value)
  }

  close(): void {
    this.onCancel(null)
    this.channel.setStreamHandler(null)
  }
}

export function values(entries: Record<string, Object>): Map<string, Object> {
  const result = new Map<string, Object>()
  Object.keys(entries).forEach((key: string) => result.set(key, entries[key]))
  return result
}
