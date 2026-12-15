import { common, wantAgent, WantAgent } from '@kit.AbilityKit'
import { avSession } from '@kit.AVSessionKit'
import { backgroundTaskManager } from '@kit.BackgroundTasksKit'
import { notificationManager } from '@kit.NotificationKit'
import { MethodCall } from '@ohos/flutter_ohos'
import { Events, values } from './Channels'

export class RemotePlayback {
  private context: common.UIAbilityContext
  private events: Events
  private session?: avSession.AVSession
  private current = ''
  private requested = ''
  private background = false
  private running = false
  private pending: Promise<void> = Promise.resolve()
  private notified = false

  constructor(context: common.UIAbilityContext, events: Events) {
    this.context = context
    this.events = events
  }

  private launcher(): Promise<WantAgent> {
    return wantAgent.getWantAgent({
      wants: [{ bundleName: this.context.abilityInfo.bundleName, abilityName: this.context.abilityInfo.name }],
      operationType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    })
  }

  async notify(call: MethodCall): Promise<void> {
    if (!await notificationManager.isNotificationEnabled()) {
      if (this.notified || this.background) return
      this.notified = true
      try {
        await notificationManager.requestEnableNotification(this.context)
      } catch {
        return
      }
    }
    await notificationManager.publish({
      id: call.argument('id') as number,
      wantAgent: await this.launcher(),
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: call.argument('title') as string, text: call.argument('preview') as string }
      }
    })
  }

  async dismiss(id: number): Promise<void> {
    await notificationManager.cancel(id).catch(() => {})
  }

  backgroundChanged(value: boolean): void {
    this.background = value
    this.update()
  }

  setSession(id: string, active: boolean): Promise<void> {
    if (active) this.requested = id
    else if (id === this.requested) this.requested = ''
    return this.update()
  }

  close(): void {
    this.requested = ''
    this.update()
  }

  private update(): Promise<void> {
    this.pending = this.pending.then(() => this.sync()).catch(() => this.release())
    return this.pending
  }

  private async release(): Promise<void> {
    if (this.running) {
      this.running = false
      await backgroundTaskManager.stopBackgroundRunning(this.context).catch(() => {})
    }
    const session = this.session
    this.current = ''
    this.session = undefined
    if (session) {
      await session.deactivate().catch(() => {})
      await session.destroy().catch(() => {})
    }
  }

  private async sync(): Promise<void> {
    const id = this.background ? this.requested : ''
    if (id === this.current) return
    await this.release()
    if (!id || !this.background || this.requested !== id) return
    const launcher = await this.launcher()
    const session = await avSession.createAVSession(this.context, 'Osmium', 'audio')
    this.session = session
    this.current = id
    const disconnect = (): void => {
      if (this.session !== session || this.requested !== id) return
      this.events.send(values({ 'kind': 'remote_disconnect_requested', 'sessionId': id }))
    }
    session.on('stop', disconnect)
    session.on('pause', disconnect)
    await session.setLaunchAbility(launcher)
    const title = this.context.resourceManager.getStringSync($r('app.string.remote_session').id)
    await session.setAVMetadata({ assetId: 'osmium-remote', title: title, artist: 'Osmium' })
    await session.activate()
    await session.setAVPlaybackState({ state: avSession.PlaybackState.PLAYBACK_STATE_PLAY })
    if (!this.background || this.requested !== id) return
    await backgroundTaskManager.startBackgroundRunning(this.context,
      backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK, launcher)
    this.running = true
  }
}
