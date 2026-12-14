import { common } from '@kit.AbilityKit';
import { url } from '@kit.ArkTS';
import { notificationManager } from '@kit.NotificationKit';
import { OsmiumApi } from './OsmiumApi';
import { Store } from './Store';

export interface MessageItem {
  id: number;
  title: string;
  preview: string;
  publishedAt: number;
}

export interface MessageRun {
  text: string;
  bold?: boolean;
  italic?: boolean;
  code?: boolean;
  image?: string;
  link?: string;
}

export interface MessageBlock {
  kind: string;
  level?: number;
  indent?: number;
  marker?: string;
  runs: MessageRun[];
}

export interface MessageDocument extends MessageItem {
  blocks: MessageBlock[];
}

export interface MessagePage {
  items: MessageItem[];
  latestId: number;
  latestShareId?: number;
  nextCursor?: string | null;
  nextBefore?: number | null;
}

interface MessageReceipt {
  id: number;
  deleted: boolean;
}

export class MessageCenter {
  static onRefresh: ((page: MessagePage) => void) | null = null;
  private static timer: number = -1;
  private static latest: number = 0;
  private static privateLatest: number = 0;
  private static currentOwner: string = '';
  private static revision: number = 0;
  private static current: Promise<MessagePage> | null = null;
  private static acknowledge: boolean = false;
  private static context: common.UIAbilityContext | null = null;

  static start(context: common.UIAbilityContext): void {
    MessageCenter.context = context;
    if (MessageCenter.timer >= 0) return;
    MessageCenter.poll();
    MessageCenter.timer = setInterval(() => MessageCenter.poll(), 30000);
  }

  static stop(): void {
    if (MessageCenter.timer >= 0) clearInterval(MessageCenter.timer);
    MessageCenter.timer = -1;
    MessageCenter.context = null;
  }

  private static poll(): void {
    const owner = MessageCenter.owner();
    MessageCenter.refresh().then((page: MessagePage) => {
      if (owner === MessageCenter.owner() && MessageCenter.onRefresh !== null) MessageCenter.onRefresh(page);
    }).catch(() => {});
  }

  static owner(): string {
    return AppStorage.get<string>('messageCenterOwner') ?? '';
  }

  private static key(name: string, privateItem: boolean): string {
    return 'message_center_' + name + (privateItem ? ':private:' + MessageCenter.owner() : '');
  }

  private static syncScope(): void {
    const owner = MessageCenter.owner();
    if (MessageCenter.currentOwner === owner) return;
    MessageCenter.currentOwner = owner;
    MessageCenter.latest = 0;
    MessageCenter.privateLatest = 0;
    MessageCenter.current = null;
    MessageCenter.revision++;
    MessageCenter.acknowledge = false;
    AppStorage.setOrCreate('messageCenterHasNew', false);
  }

  static enter(): Promise<MessagePage> {
    MessageCenter.syncScope();
    MessageCenter.acknowledge = true;
    MessageCenter.seeLatest();
    return MessageCenter.refresh();
  }

  static refresh(): Promise<MessagePage> {
    MessageCenter.syncScope();
    const active = MessageCenter.current;
    if (active !== null) return active;
    const version = MessageCenter.revision;
    const next = MessageCenter.load().finally(() => {
      if (version === MessageCenter.revision) MessageCenter.current = null;
    });
    MessageCenter.current = next;
    return next;
  }

  private static async load(): Promise<MessagePage> {
    const page = await MessageCenter.more('');
    MessageCenter.latest = page.latestId;
    MessageCenter.privateLatest = page.latestShareId ?? 0;
    if (MessageCenter.acknowledge) {
      MessageCenter.seeLatest();
      MessageCenter.acknowledge = false;
    } else {
      const unread = page.latestId > Store.getNumber(MessageCenter.key('seen', false), 0) ||
        MessageCenter.privateLatest > Store.getNumber(MessageCenter.key('seen', true), 0);
      AppStorage.setOrCreate('messageCenterHasNew', unread);
    }
    const context = MessageCenter.context;
    if (context !== null) {
      for (const row of page.items) {
        const key = MessageCenter.key('notified', row.id < 0);
        if (Math.abs(row.id) <= Store.getNumber(key, 0)) continue;
        Store.setNumber(key, Math.abs(row.id));
        MessageCenter.notify(context, row, MessageCenter.owner());
      }
    }
    return page;
  }

  private static seeLatest(): void {
    for (const personal of [false, true]) {
      const key = MessageCenter.key('seen', personal);
      const latest = personal ? MessageCenter.privateLatest : MessageCenter.latest;
      if (latest > Store.getNumber(key, 0)) Store.setNumber(key, latest);
    }
    AppStorage.setOrCreate('messageCenterHasNew', false);
  }

  static async more(before: string): Promise<MessagePage> {
    const version = MessageCenter.revision;
    const page = await OsmiumApi.messageCenterData(MessageCenter.owner(), 0, before) as MessagePage;
    if (version !== MessageCenter.revision || !Array.isArray(page.items) || !Number.isSafeInteger(page.latestId) ||
      !Number.isSafeInteger(page.latestShareId ?? 0)) throw new Error('Invalid message page');
    return page;
  }

  private static readIds(personal: boolean): number[] {
    try {
      const ids = JSON.parse(Store.getString(MessageCenter.key('read', personal), '[]')) as number[];
      return Array.isArray(ids) ? ids : [];
    } catch (e) {
      return [];
    }
  }

  private static readThrough(personal: boolean): number {
    return Store.getNumber(MessageCenter.key('read_through', personal), 0);
  }

  static isUnread(id: number): boolean {
    const value = Math.abs(id);
    return value > MessageCenter.readThrough(id < 0) && !MessageCenter.readIds(id < 0).includes(value);
  }

  static canMarkAll(): boolean {
    return MessageCenter.latest > MessageCenter.readThrough(false) ||
      MessageCenter.privateLatest > MessageCenter.readThrough(true);
  }

  static markAllRead(): void {
    for (const personal of [false, true]) {
      const latest = personal ? MessageCenter.privateLatest : MessageCenter.latest;
      if (latest <= MessageCenter.readThrough(personal)) continue;
      Store.setNumber(MessageCenter.key('read_through', personal), latest);
      const remaining = MessageCenter.readIds(personal).filter((id: number) => id > latest);
      Store.setString(MessageCenter.key('read', personal), JSON.stringify(remaining));
    }
    MessageCenter.seeLatest();
  }

  static async remove(owner: string, id: number): Promise<void> {
    if (!owner || owner !== MessageCenter.owner()) throw new Error('Message unavailable');
    const receipt = await OsmiumApi.messageCenterData(owner, id, '', true) as MessageReceipt;
    if (receipt.id !== id || receipt.deleted !== true || owner !== MessageCenter.owner()) throw new Error('Invalid receipt');
    MessageCenter.revision++;
    MessageCenter.current = null;
    if (id < 0) {
      const remaining = MessageCenter.readIds(true).filter((value: number) => value !== -id);
      Store.setString(MessageCenter.key('read', true), JSON.stringify(remaining));
    }
    MessageCenter.dismiss(id);
  }

  static dismiss(id: number): void {
    notificationManager.cancel(MessageCenter.notificationId(id)).catch(() => {});
  }

  static async open(id: number): Promise<MessageDocument> {
    const version = MessageCenter.revision;
    const doc = await OsmiumApi.messageCenterData(MessageCenter.owner(), id) as MessageDocument;
    if (version !== MessageCenter.revision || doc.id !== id || !Array.isArray(doc.blocks)) throw new Error('Invalid message document');
    if (MessageCenter.isUnread(id)) {
      const ids = MessageCenter.readIds(id < 0);
      ids.push(Math.abs(id));
      Store.setString(MessageCenter.key('read', id < 0), JSON.stringify(ids));
    }
    return doc;
  }

  private static notificationId(id: number): number {
    return (Math.abs(id) % 1073741823) * 2 + (id < 0 ? 1 : 0);
  }

  static https(value?: string): string {
    if (typeof value !== 'string' || value.length > 2048) return '';
    try {
      const parsed = url.URL.parseURL(value);
      return parsed.protocol === 'https:' && parsed.hostname.length > 0 && !parsed.username && !parsed.password
        ? parsed.toString() : '';
    } catch (e) {
      return '';
    }
  }

  private static async notify(context: common.UIAbilityContext, item: MessageItem, owner: string): Promise<void> {
    try {
      if (!await notificationManager.isNotificationEnabled()) {
        if (Store.getBool('message_center_notification_requested', false)) return;
        Store.setBool('message_center_notification_requested', true);
        await notificationManager.requestEnableNotification(context);
      }
      if (MessageCenter.owner() !== owner) return;
      await notificationManager.publish({
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: { title: item.title, text: item.preview }
        },
        id: MessageCenter.notificationId(item.id)
      });
    } catch (e) {
    }
  }
}
