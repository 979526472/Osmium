#import <ColorSync/ColorSync.h>
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CommonCrypto/CommonHMAC.h>

NS_ASSUME_NONNULL_BEGIN

// Keep hardware identifiers on the Mac. Only short, installation-scoped tags
// are stored as preferences or included in the encrypted display list.
static inline NSArray<NSString *> *OsmiumDisplayKeys(NSArray<NSNumber *> *ids) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *salt;
    @synchronized (defaults) {
        salt = [defaults stringForKey:@"OsmiumDisplayKeySalt"];
        if (!salt.length) {
            salt = NSUUID.UUID.UUIDString;
            [defaults setObject:salt forKey:@"OsmiumDisplayKeySalt"];
        }
    }
    NSMutableArray<NSString *> *keys = [NSMutableArray arrayWithCapacity:ids.count];
    for (NSNumber *number in ids) {
        CGDirectDisplayID display = number.unsignedIntValue;
        CFUUIDRef uuid = CGDisplayCreateUUIDFromDisplayID(display);
        NSString *identifier = uuid ? CFBridgingRelease(CFUUIDCreateString(NULL, uuid)) : @"";
        if (uuid) CFRelease(uuid);
        // A sibling may share either identifier. Build the same key with or without it.
        uint32_t serial = CGDisplaySerialNumber(display);
        NSString *key = identifier;
        if (serial && serial != UINT32_MAX) {
            key = [NSString stringWithFormat:@"s:%u:%u:%u", CGDisplayVendorNumber(display), CGDisplayModelNumber(display), serial];
            if (identifier.length) key = [key stringByAppendingFormat:@":%@", identifier];
        }
        [keys addObject:key];
    }
    NSCountedSet *devices = [[NSCountedSet alloc] initWithArray:keys];
    for (NSUInteger i = 0; i < keys.count; ++i) {
        NSString *key = keys[i];
        if (!key.length || [devices countForObject:key] > 1) {
            // Indistinguishable panels can only follow the logical output.
            key = [NSString stringWithFormat:@"u:%@:%u", key, CGDisplayUnitNumber(ids[i].unsignedIntValue)];
        }
        NSData *bytes = [key dataUsingEncoding:NSUTF8StringEncoding];
        unsigned char tag[32];
        CCHmac(kCCHmacAlgSHA256, salt.UTF8String, [salt lengthOfBytesUsingEncoding:NSUTF8StringEncoding],
               bytes.bytes, bytes.length, tag);
        keys[i] = [[NSData dataWithBytes:tag length:12] base64EncodedStringWithOptions:0];
    }
    return keys;
}

NS_ASSUME_NONNULL_END
