// Savitech A2DP signaling from the LHDC V5 and V3 implementations in the
// Savitech LHDC Codec for AOSP 13.0.0r2. The V3 endpoint also selects V4 or
// LLAC through its feature bits.

#import "A2DPCodec.h"
#import "A2DPProtocol.h"
#import "LegacyLhdcEncoder.h"
#import "LhdcEncoder.h"

enum {
    kLhdcRateByte = 8,
    kLhdcV5DepthByte = 9,
    kLhdcV5VersionByte = 10,
    kLhdcLegacyVersionByte = 9,
    kLhdcLegacyFeaturesByte = 10,
    kLhdcV5ElementSize = 13,
    kLhdcLegacyElementSize = 11,

    kLhdcV5Version1 = 0x01,
    kLhdcV5Frame5ms = 0x10,
    kLhdcV5Depth24 = 0x02,
    kLhdcV5Depth16 = 0x04,
    kLhdcV5MinRateMask = 0xC0,

    kLhdcLegacyDepth24 = 0x10,
    kLhdcLegacyDepth16 = 0x20,
    kLhdcLegacyVersionMask = 0x0F,
    kLhdcLegacyVersion3 = 0x01,
    kLhdcLegacyVersion4 = 0x02,
    kLhdcLegacyVersion3Alias = 0x08,
    kLhdcLegacySplitNone = 0x01,
    kLhdcLegacyMinimumRate = 0x20,
    kLhdcLegacyLLAC = 0x80,
    kLhdcLegacyV4 = 0x80,

    kLhdcMaxRateMask = 0x30,
    kLhdcQualityAdaptive = -1,
    kLhdcQuality128 = 1,
    kLhdcV5Quality160 = 1,
    kLhdcV5Quality256 = 3,
    kLhdcQuality320 = 4,
    kLhdcQuality400 = 5,
    kLhdcQuality500 = 6,
    kLhdcQuality900 = 7,
    kLhdcQuality1000 = 8,
};

static const struct {
    double rate;
    uint8_t v5Bit;
    uint8_t legacyBit;
} kLhdcRates[] = {
    { 44100, 0x20, 0x08 }, { 48000, 0x10, 0x04 },
    { 96000, 0x04, 0x01 }, { 192000, 0x01, 0 },
};

static uint8_t LhdcRateBit(double rate, BOOL v5, BOOL llac) {
    if (llac && rate > 48000) return 0;
    for (size_t i = 0; i < sizeof(kLhdcRates) / sizeof(kLhdcRates[0]); i++) {
        if (kLhdcRates[i].rate == rate) return v5 ? kLhdcRates[i].v5Bit : kLhdcRates[i].legacyBit;
    }
    return 0;
}

static NSInteger LhdcSelectQuality(NSArray<CodecPreset *> *presets, NSInteger preferred, NSInteger minimum,
                                   NSInteger maximum, double rate, double limitKbps) {
    for (CodecPreset *preset in presets) {
        if (preset.identifier > MAX(preferred, minimum) || preset.identifier > maximum || preset.identifier < minimum) continue;
        if (limitKbps <= 0 || [preset kbpsAtSampleRate:rate] <= limitKbps) return preset.identifier;
    }
    return -1;
}

@interface LHDCCodec : A2DPCodec
@property (nonatomic, readonly) NSInteger encoderVersion; // V5 uses its own API. Legacy values are 1–4.
@end

@implementation LHDCCodec

- (NSString *)vendorName { return @"Savitech"; }
- (BOOL)isPremium { return YES; }
- (NSArray<NSNumber *> *)badgeColors { return @[@0x3B97D9, @0x3DB6A5]; }
- (NSString *)trademark { return @"LHDC and LLAC are trademarks of Savitech Corporation."; }
- (NSInteger)defaultPresetID { return kLhdcQuality400; }

- (NSArray<NSNumber *> *)sampleRatesInCapability:(NSData *)element {
    if (![self matchesElement:element]) return @[];
    BOOL v5 = self.encoderVersion == 5;
    BOOL llac = self.encoderVersion == 4;
    const uint8_t *bytes = element.bytes;
    uint8_t depthMask = v5 ? kLhdcV5Depth24 | kLhdcV5Depth16 : kLhdcLegacyDepth24 | kLhdcLegacyDepth16;
    if (!(bytes[v5 ? kLhdcV5DepthByte : kLhdcRateByte] & depthMask)) return @[];
    NSMutableArray<NSNumber *> *rates = [NSMutableArray array];
    for (size_t i = 0; i < sizeof(kLhdcRates) / sizeof(kLhdcRates[0]); i++) {
        double rate = kLhdcRates[i].rate;
        if (bytes[kLhdcRateByte] & LhdcRateBit(rate, v5, llac)) [rates addObject:@(rate)];
    }
    return rates;
}

- (NSInteger)encoderVersion { return 0; }

- (CodecConfiguration *)configurationWithBytes:(const uint8_t *)bytes length:(size_t)len sampleRate:(double)rate
                                  bitsPerSample:(int)bits quality:(NSInteger)quality minimumQuality:(NSInteger)minimum
                                       adaptive:(BOOL)adaptive {
    double kbps = [[self presetWithID:quality] kbpsAtSampleRate:rate];
    double minimumKbps = [[self presetWithID:minimum] kbpsAtSampleRate:rate];
    NSString *mode = adaptive ? [NSString stringWithFormat:@"adaptive bitrate (up to %g kbps)", kbps]
                              : [NSString stringWithFormat:@"%g kbps", kbps];
    NSString *summary = [NSString stringWithFormat:@"%@ %g kHz/%d-bit stereo, %@", self.displayName, rate / 1000, bits, mode];
    return [[CodecConfiguration alloc] initWithCodec:self.identifier element:[NSData dataWithBytes:bytes length:len]
                                         sampleRate:rate bitsPerSample:bits nominalKbps:kbps summary:summary
                                         parameters:@{ @"version": @(self.encoderVersion), @"quality": @(quality),
                                                       @"minQuality": @(minimum), @"minimumKbps": @(minimumKbps),
                                                       @"adaptive": @(adaptive) }];
}

@end

@interface LHDCV5Codec : LHDCCodec
@end

@implementation LHDCV5Codec

+ (void)load { [A2DPCodec registerCodecClass:self]; }
- (CodecID)identifier { return CodecIDLHDCV5; }
- (NSString *)displayName { return @"LHDC V5"; }
- (NSInteger)encoderVersion { return 5; }
- (NSInteger)rank { return 5; }
- (NSInteger)defaultPresetID { return kLhdcQualityAdaptive; }
- (NSString *)credit { return @"LHDC V5 Encoder — WillyBilly06 and the Android Open Source Project · Apache License 2.0"; }
- (NSURL *)creditURL { return [NSURL URLWithString:@"https://github.com/WillyBilly06/LHDC-V5-Encoder"]; }

- (NSArray<CodecPreset *> *)presets {
    return @[
        [CodecPreset adaptivePresetWithID:kLhdcQualityAdaptive kbps:1000 kbps44:900 minimumKbps:160],
        [CodecPreset presetWithID:kLhdcQuality1000 kbps:1000 kbps44:1000],
        [CodecPreset presetWithID:kLhdcQuality900 kbps:900 kbps44:900],
        // Keep persisted standard quality IDs. The new presets use their bitrate as their ID.
        [CodecPreset presetWithID:850 kbps:850 kbps44:850],
        [CodecPreset presetWithID:825 kbps:825 kbps44:825],
        [CodecPreset presetWithID:800 kbps:800 kbps44:800],
        [CodecPreset presetWithID:750 kbps:750 kbps44:750],
        [CodecPreset presetWithID:700 kbps:700 kbps44:700],
        [CodecPreset presetWithID:600 kbps:600 kbps44:600],
        [CodecPreset presetWithID:550 kbps:550 kbps44:550],
        [CodecPreset presetWithID:525 kbps:525 kbps44:525],
        // 510 kbps is the largest single frame whose packet (348 + 18 bytes) still fits a 3-slot 2-DH3 packet (367 bytes)
        [CodecPreset presetWithID:510 kbps:510 kbps44:510],
        [CodecPreset presetWithID:kLhdcQuality500 kbps:500 kbps44:480],
        [CodecPreset presetWithID:kLhdcQuality400 kbps:400 kbps44:400],
        [CodecPreset presetWithID:kLhdcQuality320 kbps:320 kbps44:320],
        [CodecPreset presetWithID:3 kbps:256 kbps44:240],
        [CodecPreset presetWithID:2 kbps:192 kbps44:192],
        [CodecPreset presetWithID:1 kbps:160 kbps44:160],
        [CodecPreset presetWithID:0 kbps:64 kbps44:64],
    ];
}

- (NSData *)fullCapabilityElement {
    static const uint8_t element[] = { 0x00, 0xFF, 0x3A, 0x05, 0x00, 0x00, 0x35, 0x4C, 0x35, 0x06, 0x11, 0, 0 };
    return [NSData dataWithBytes:element length:sizeof element];
}

- (BOOL)matchesElement:(NSData *)element {
    return A2DPIsVendorElement(element, kLhdcVendorID, kLhdcV5CodecID, kLhdcV5ElementSize) &&
           (((const uint8_t *)element.bytes)[0] >> 4) == kMediaAudio;
}

- (NSArray<NSNumber *> *)sampleRatesInCapability:(NSData *)element {
    if (![self matchesElement:element]) return @[];
    const uint8_t *bytes = element.bytes;
    const uint8_t required = kLhdcV5Version1 | kLhdcV5Frame5ms;
    if ((bytes[kLhdcV5VersionByte] & required) != required) return @[];
    return [super sampleRatesInCapability:element];
}

- (CodecConfiguration *)configurationForCapability:(NSData *)element sampleRate:(double)rate options:(CodecOptions *)options {
    if (![[self sampleRatesInCapability:element] containsObject:@(rate)]) return nil;
    const uint8_t *remote = element.bytes;
    uint8_t depthAndLimits = remote[kLhdcV5DepthByte];
    uint8_t depth = (depthAndLimits & kLhdcV5Depth24) ? kLhdcV5Depth24 : kLhdcV5Depth16;
    static const NSInteger maximum[] = { kLhdcQuality1000, kLhdcQuality400, kLhdcQuality500, kLhdcQuality900 };
    static const NSInteger minimum[] = { 0, 1, 3, kLhdcQuality400 };
    CodecPreset *preset = [self presetForOptions:options];
    NSInteger minQuality = minimum[(depthAndLimits & kLhdcV5MinRateMask) >> 6];
    NSInteger maxQuality = maximum[(depthAndLimits & kLhdcMaxRateMask) >> 4];
    if (preset.adaptive) {
        minQuality = MAX(minQuality, rate >= 96000 ? kLhdcV5Quality256 : kLhdcV5Quality160);
        // Use Savitech's low-rate ceiling for adaptive probing. At 96/192 kHz the 1 Mbps tier is available.
        if (rate < 96000) maxQuality = MIN(maxQuality, kLhdcQuality900);
    }
    double floor = [[self presetWithID:minQuality] kbpsAtSampleRate:rate];
    double ceiling = [[self presetWithID:maxQuality] kbpsAtSampleRate:rate];
    if (!preset.adaptive) ceiling = MIN(ceiling, MAX(floor, [preset kbpsAtSampleRate:rate]));
    double rememberedLimit = [options.maxKbps[self.identifier] doubleValue];
    if (rememberedLimit > 0) ceiling = MIN(ceiling, rememberedLimit);
    CodecPreset *selected = nil;
    for (CodecPreset *candidate in self.presets) {
        double kbps = [candidate kbpsAtSampleRate:rate];
        if (!candidate.adaptive && kbps >= floor && kbps <= ceiling) {
            selected = candidate;
            break;
        }
    }
    if (!selected) return nil;
    uint8_t config[kLhdcV5ElementSize];
    memcpy(config, remote, kLhdcRateByte);
    config[kLhdcRateByte] = LhdcRateBit(rate, YES, NO);
    config[kLhdcV5DepthByte] = depth | (depthAndLimits & (kLhdcMaxRateMask | kLhdcV5MinRateMask));
    config[kLhdcV5VersionByte] = kLhdcV5Version1 | kLhdcV5Frame5ms;
    config[11] = 0;
    config[12] = 0;
    return [self configurationWithBytes:config length:sizeof config sampleRate:rate
                           bitsPerSample:depth == kLhdcV5Depth24 ? 24 : 16 quality:selected.identifier minimumQuality:minQuality
                                adaptive:preset.adaptive];
}

- (id<A2DPEncoder>)encoderForConfiguration:(CodecConfiguration *)configuration outMTU:(uint16_t)outMTU
                                   options:(CodecOptions *)options error:(NSString **)error {
    return A2DPOpenLHDCEncoder(configuration, outMTU, options, error);
}

@end

@interface LegacyLHDCCodec : LHDCCodec
@end

@implementation LegacyLHDCCodec

- (NSString *)credit { return @"LHDC_Codes — bcyj · GNU General Public License v3.0"; }
- (NSURL *)creditURL { return [NSURL URLWithString:@"https://github.com/bcyj/LHDC_Codes"]; }

- (NSArray<CodecPreset *> *)presets {
    NSMutableArray<CodecPreset *> *presets = [NSMutableArray array];
    if (self.encoderVersion != 4) {
        [presets addObject:[CodecPreset presetWithID:kLhdcQuality900 kbps:900 kbps44:900]];
        [presets addObject:[CodecPreset presetWithID:kLhdcQuality500 kbps:500 kbps44:500]];
    }
    [presets addObjectsFromArray:@[
        [CodecPreset presetWithID:kLhdcQuality400 kbps:400 kbps44:400],
        [CodecPreset presetWithID:kLhdcQuality320 kbps:320 kbps44:320],
        [CodecPreset presetWithID:3 kbps:256 kbps44:256],
        [CodecPreset presetWithID:2 kbps:192 kbps44:192],
        [CodecPreset presetWithID:kLhdcQuality128 kbps:128 kbps44:128],
    ]];
    return presets;
}

- (NSData *)fullCapabilityElement {
    NSInteger version = self.encoderVersion;
    uint8_t element[] = { 0x00, 0xFF, 0x3A, 0x05, 0x00, 0x00, 0x33, 0x4C, 0x3D, 0x01, 0x01 };
    if (version == 1) element[6] = 0x32;
    if (version == 3) element[kLhdcLegacyFeaturesByte] |= kLhdcLegacyV4;
    if (version == 4) {
        element[kLhdcRateByte] = 0x3C;
        element[kLhdcLegacyVersionByte] |= kLhdcLegacyLLAC;
    }
    return [NSData dataWithBytes:element length:sizeof element];
}

- (BOOL)matchesElement:(NSData *)element {
    NSInteger version = self.encoderVersion;
    if (!A2DPIsVendorElement(element, kLhdcVendorID, version == 1 ? kLhdcV2CodecID : kLhdcV3CodecID, kLhdcLegacyElementSize))
        return NO;
    const uint8_t *bytes = element.bytes;
    if ((bytes[0] >> 4) != kMediaAudio) return NO;
    uint8_t revision = bytes[kLhdcLegacyVersionByte] & kLhdcLegacyVersionMask;
    if (version == 1) return revision == 0 || (revision & kLhdcLegacyVersion3);
    if (!(revision & (kLhdcLegacyVersion3 | kLhdcLegacyVersion4)) && revision != kLhdcLegacyVersion3Alias) return NO;
    if (version == 3) return (bytes[kLhdcLegacyFeaturesByte] & kLhdcLegacyV4) != 0;
    if (version == 4) return (bytes[kLhdcLegacyVersionByte] & kLhdcLegacyLLAC) != 0;
    return YES;
}

- (CodecConfiguration *)configurationForCapability:(NSData *)element sampleRate:(double)rate options:(CodecOptions *)options {
    if (![[self sampleRatesInCapability:element] containsObject:@(rate)]) return nil;
    const uint8_t *remote = element.bytes;
    NSInteger version = self.encoderVersion;
    BOOL llac = version == 4;
    uint8_t depth = (remote[kLhdcRateByte] & kLhdcLegacyDepth24) ? kLhdcLegacyDepth24 : kLhdcLegacyDepth16;
    uint8_t bitrate = remote[kLhdcLegacyVersionByte] & kLhdcMaxRateMask;
    static const NSInteger maximum[] = { kLhdcQuality900, kLhdcQuality500, kLhdcQuality400, kLhdcQuality400 };
    uint8_t features = remote[kLhdcLegacyFeaturesByte] & kLhdcLegacyMinimumRate;
    NSInteger minimum = kLhdcQuality128;
    if (features && !llac) minimum = rate == 96000 ? kLhdcQuality400 : kLhdcQuality320;
    NSInteger quality = LhdcSelectQuality(self.presets, [self presetForOptions:options].identifier, minimum,
                                          maximum[bitrate >> 4], rate, [options.maxKbps[self.identifier] doubleValue]);
    if (quality < 0) return nil;
    uint8_t revision = remote[kLhdcLegacyVersionByte] & kLhdcLegacyVersionMask;
    if (version == 1) {
        revision &= kLhdcLegacyVersion3;
    } else if ((revision & kLhdcLegacyVersion4) && (version == 3 || !(revision & kLhdcLegacyVersion3))) {
        revision = kLhdcLegacyVersion4;
    } else {
        // Savitech treats the legacy compatibility value 0x08 as revision 0x01.
        revision = kLhdcLegacyVersion3;
    }
    uint8_t config[kLhdcLegacyElementSize];
    memcpy(config, remote, kLhdcRateByte);
    config[kLhdcRateByte] = depth | LhdcRateBit(rate, NO, llac);
    config[kLhdcLegacyVersionByte] = revision | bitrate | (llac ? kLhdcLegacyLLAC : 0);
    config[kLhdcLegacyFeaturesByte] = features | kLhdcLegacySplitNone | (version == 3 ? kLhdcLegacyV4 : 0);
    return [self configurationWithBytes:config length:sizeof config sampleRate:rate
                           bitsPerSample:depth == kLhdcLegacyDepth24 ? 24 : 16 quality:quality minimumQuality:minimum
                                adaptive:NO];
}

- (id<A2DPEncoder>)encoderForConfiguration:(CodecConfiguration *)configuration outMTU:(uint16_t)outMTU
                                   options:(CodecOptions *)options error:(NSString **)error {
    return A2DPOpenLegacyLHDCEncoder(configuration, outMTU, error);
}

@end

@interface LHDCV2Codec : LegacyLHDCCodec
@end

@implementation LHDCV2Codec
+ (void)load { [A2DPCodec registerCodecClass:self]; }
- (CodecID)identifier { return CodecIDLHDCV2; }
- (NSString *)displayName { return @"LHDC V2"; }
- (NSInteger)encoderVersion { return 1; }
- (NSInteger)rank { return 25; }
@end

@interface LHDCV3Codec : LegacyLHDCCodec
@end

@implementation LHDCV3Codec
+ (void)load { [A2DPCodec registerCodecClass:self]; }
- (CodecID)identifier { return CodecIDLHDCV3; }
- (NSString *)displayName { return @"LHDC V3"; }
- (NSInteger)encoderVersion { return 2; }
- (NSInteger)rank { return 20; }
@end

@interface LHDCV4Codec : LegacyLHDCCodec
@end

@implementation LHDCV4Codec
+ (void)load { [A2DPCodec registerCodecClass:self]; }
- (CodecID)identifier { return CodecIDLHDCV4; }
- (NSString *)displayName { return @"LHDC V4"; }
- (NSInteger)encoderVersion { return 3; }
- (NSInteger)rank { return 15; }
@end

@interface LLACCodec : LegacyLHDCCodec
@end

@implementation LLACCodec
+ (void)load { [A2DPCodec registerCodecClass:self]; }
- (CodecID)identifier { return CodecIDLLAC; }
- (NSString *)displayName { return @"LLAC"; }
- (NSInteger)encoderVersion { return 4; }
- (NSInteger)rank { return 45; }
@end
