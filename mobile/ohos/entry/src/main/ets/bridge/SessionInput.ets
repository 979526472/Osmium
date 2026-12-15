import { inputDevice, pointer } from '@kit.InputKit'
import { vibrator } from '@kit.SensorServiceKit'
import { KeyCode } from '@ohos.multimodalInput.keyCode'
import { Events, values } from './Channels'

const buttons = new Map<number, number>([
  [KeyCode.KEYCODE_DPAD_UP, 0x0001], [KeyCode.KEYCODE_DPAD_DOWN, 0x0002],
  [KeyCode.KEYCODE_DPAD_LEFT, 0x0004], [KeyCode.KEYCODE_DPAD_RIGHT, 0x0008],
  [KeyCode.KEYCODE_BUTTON_START, 0x0010], [KeyCode.KEYCODE_BUTTON_SELECT, 0x0020],
  [KeyCode.KEYCODE_BUTTON_THUMBL, 0x0040], [KeyCode.KEYCODE_BUTTON_THUMBR, 0x0080],
  [KeyCode.KEYCODE_BUTTON_L1, 0x0100], [KeyCode.KEYCODE_BUTTON_R1, 0x0200],
  [KeyCode.KEYCODE_BUTTON_A, 0x1000], [KeyCode.KEYCODE_BUTTON_B, 0x2000],
  [KeyCode.KEYCODE_BUTTON_X, 0x4000], [KeyCode.KEYCODE_BUTTON_Y, 0x8000]
])

function stick(value: number): number {
  return Math.round(Math.max(-1, Math.min(1, value)) * 32767)
}

function trigger(value: number): number {
  return Math.round(Math.max(0, Math.min(1, value)) * 255)
}

export class SessionInput {
  static current?: SessionInput
  private events: Events
  private captured = false
  private previousVisible = true
  private device = -1
  private pressed = 0
  private triggers = 0
  private mouseButtons = new Set<number>()
  private axes = new Map<AxisModel, number>()
  private changed = (change: inputDevice.DeviceListener): void => {
    if (change.type === 'remove' && change.deviceId === this.device) this.disconnect()
  }

  constructor(events: Events) {
    this.events = events
  }

  start(): void {
    if (SessionInput.current === this) return
    SessionInput.current?.close()
    SessionInput.current = this
    inputDevice.on('change', this.changed)
  }

  close(): void {
    if (SessionInput.current !== this) return
    SessionInput.current = undefined
    this.reset()
    inputDevice.off('change', this.changed)
  }

  reset(): void {
    this.capture(false)
    this.disconnect()
  }

  capture(enabled: boolean): boolean {
    if (enabled && (SessionInput.current !== this || !this.events.listening)) return false
    if (this.captured === enabled) return true
    if (!enabled) {
      this.mouseButtons.forEach((button: number) =>
        this.events.send(values({ 'kind': 'pointer_button', 'button': button, 'isDown': false })))
      this.mouseButtons.clear()
    }
    try {
      if (enabled) this.previousVisible = pointer.isPointerVisibleSync()
      pointer.setPointerVisibleSync(enabled ? false : this.previousVisible)
    } catch {
      if (enabled) return false
    }
    this.captured = enabled
    this.events.send(values({ 'kind': 'pointer_capture', 'active': enabled }))
    return true
  }

  mouse(event: MouseEvent): void {
    if (!this.captured) return
    if (event.action === MouseAction.Move || event.action === MouseAction.Hover) {
      const x = event.rawDeltaX ?? 0
      const y = event.rawDeltaY ?? 0
      if (x || y) this.events.send(values({ 'kind': 'pointer_delta', 'dx': x, 'dy': y }))
    } else if (event.action === MouseAction.Press || event.action === MouseAction.Release) {
      const button = [1, 3, 2, 4, 5][event.button]
      if (!button) return
      const down = event.action === MouseAction.Press
      if (down) this.mouseButtons.add(button)
      else this.mouseButtons.delete(button)
      this.events.send(values({ 'kind': 'pointer_button', 'button': button, 'isDown': down }))
    }
  }

  wheel(event: AxisEvent): void {
    if (!this.captured) return
    this.events.send(values({ 'kind': 'pointer_wheel', 'dx': event.getHorizontalAxisValue(),
      'dy': event.getVerticalAxisValue() }))
  }

  key(event: KeyEvent): boolean {
    if (event.keySource !== KeySource.JOYSTICK) return false
    const code = event.keyCode
    const mask = buttons.get(code) ?? 0
    const bit: number = code === KeyCode.KEYCODE_BUTTON_L2 ? 1 : code === KeyCode.KEYCODE_BUTTON_R2 ? 2 : 0
    if (!mask && !bit) return false
    const down = event.type === KeyType.Down
    if (!down && event.deviceId !== this.device) return true
    this.select(event.deviceId)
    if (mask) this.pressed = down ? this.pressed | mask : this.pressed & ~mask
    else this.triggers = down ? this.triggers | bit : this.triggers & (3 ^ bit)
    this.publish()
    return true
  }

  motion(event: FocusAxisEvent): void {
    if (!event.axisMap.size) return
    this.select(event.deviceId ?? 0)
    event.axisMap.forEach((value: number, axis: AxisModel) => this.axes.set(axis, value))
    this.publish()
    event.stopPropagation()
  }

  private select(id: number): void {
    if (id === this.device) return
    this.disconnect()
    this.device = id
  }

  private disconnect(): void {
    if (this.device < 0) return
    this.rumble(0, 0)
    this.device = -1
    this.pressed = 0
    this.triggers = 0
    this.axes.clear()
    this.publish()
  }

  private publish(): void {
    const ax = this.axes
    const horizontal = ax.get(AxisModel.ABS_HAT0X) ?? 0
    const vertical = ax.get(AxisModel.ABS_HAT0Y) ?? 0
    const hat = (horizontal > 0.5 ? 8 : horizontal < -0.5 ? 4 : 0) |
      (vertical > 0.5 ? 2 : vertical < -0.5 ? 1 : 0)
    this.events.send(values({
      'kind': 'gamepad', 'controllerIndex': 0, 'connected': this.device >= 0 ? 1 : 0,
      'buttonsMask': this.pressed | hat,
      'leftTrigger': (this.triggers & 1) ? 255 : trigger(ax.get(AxisModel.ABS_BRAKE) ?? 0),
      'rightTrigger': (this.triggers & 2) ? 255 : trigger(ax.get(AxisModel.ABS_GAS) ?? 0),
      'leftThumbX': stick(ax.get(AxisModel.ABS_X) ?? 0),
      'leftThumbY': -stick(ax.get(AxisModel.ABS_Y) ?? 0),
      'rightThumbX': stick(ax.get(AxisModel.ABS_Z) ?? ax.get(AxisModel.ABS_RX) ?? 0),
      'rightThumbY': -stick(ax.get(AxisModel.ABS_RZ) ?? ax.get(AxisModel.ABS_RY) ?? 0)
    }))
  }

  rumble(left: number, right: number): void {
    if (this.device < 0) return
    try {
      const motors = vibrator.getVibratorInfoSync({ deviceId: this.device })
      motors.forEach((motor: vibrator.VibratorInfo, index: number) => {
        const power = motors.length === 1 ? Math.max(left, right) : index === 0 ? left : right
        if (power > 0) {
          vibrator.startVibration({ type: 'time', duration: Math.min(250, 20 + power) },
            { usage: 'physicalFeedback', deviceId: motor.deviceId, id: motor.vibratorId }).catch(() => {})
        } else {
          vibrator.stopVibration({ deviceId: motor.deviceId, vibratorId: motor.vibratorId }).catch(() => {})
        }
      })
    } catch {
      return
    }
  }
}
