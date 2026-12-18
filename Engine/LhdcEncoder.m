#import "LhdcEncoder.h"
#import "BitrateAdapter.h"
#include "lhdcv5_enc.h"
#include <math.h>
#include <stdatomic.h>

// AOSP a2dp_vendor_lhdcv5_encoder.cc sends RTP, then a two-byte codec header:
// the number of frames in bits 2–7 of the first byte and an 8-bit sequence in the second byte.
static const size_t kLhdcPayloadHeaderBytes = 2;
static const uint32_t kLhdcSSRC = 1;

static NSArray<NSNumber *> *BitratesForMTU(CodecID codecID, uint32_t rate, uint32_t payloadMTU) {
    NSMutableArray<NSNumber *> *bitrates = [NSMutableArray array];
    A2DPCodec *codec = [A2DPCodec codecWithID:codecID];
    for (CodecPreset *preset in codec.presets) {
        if (preset.adaptive) continue;
        uint32_t kbps = (uint32_t)[preset kbpsAtSampleRate:rate];
        uint32_t frameBytes = 0;
        if (lhdcv5_enc_frame_bytes(rate, kbps, &frameBytes) == LHDC_FRET_SUCCESS && frameBytes <= payloadMTU) {
            [bitrates addObject:@(kbps)];
        }
    }
    return bitrates;
}

static NSUInteger FirstTierAtMost(NSArray<NSNumber *> *bitrates, double ceiling) {
    return [bitrates indexOfObjectPassingTest:^BOOL(NSNumber *kbps, NSUInteger index, BOOL *stop) {
        return kbps.doubleValue <= ceiling;
    }];
}

@interface LHDCV5Encoder : NSObject <A2DPEncoder>
@property (nonatomic) uint16_t rtpSequence;
@property (nonatomic) uint32_t rtpTimestamp;
- (instancetype)initWithConfiguration:(CodecConfiguration *)configuration outMTU:(uint16_t)outMTU
                             guardKey:(NSString *)guardKey error:(NSString **)error;
@end

@implementation LHDCV5Encoder {
    lhdcv5_enc_t *_encoder;
    NSMutableData *_packet;
    NSMutableData *_pcm16;
    uint32_t _frames;
    uint32_t _rate;
    uint32_t _bits;
    uint32_t _payloadMTU;
    BOOL _lowLatency;
    NSArray<NSNumber *> *_mtuBitrates;
    NSArray<NSNumber *> *_adaptiveBitrates;
    _Atomic(uint32_t) _bitrate;
    uint32_t _adaptiveMinimum;
    double _lastPacketSeconds;
    double _backlogSeconds;
    NSString *_guardKey;
    BitrateAdapter *_adapter;
    NSString *_adaptiveError;
}

- (instancetype)initWithConfiguration:(CodecConfiguration *)configuration outMTU:(uint16_t)outMTU
                             guardKey:(NSString *)guardKey error:(NSString **)error {
    if (!(self = [super init])) return nil;
    size_t headerLength = kRTPHeaderBytes + kLhdcPayloadHeaderBytes;
    if (outMTU < headerLength + LHDC_MTU_MIN) {
        if (error) *error = [NSString stringWithFormat:@"Media channel MTU %u is too small for LHDC-V", outMTU];
        return nil;
    }
    _payloadMTU = (uint32_t)MIN(outMTU - headerLength, LHDC_MTU_MAX);
    _rate = (uint32_t)configuration.sampleRate;
    _mtuBitrates = BitratesForMTU(configuration.codec, _rate, _payloadMTU);
    uint32_t minimum = [configuration.parameters[@"minimumKbps"] unsignedIntValue];
    NSUInteger tier = FirstTierAtMost(_mtuBitrates, configuration.nominalKbps);
    if (tier == NSNotFound || _mtuBitrates[tier].unsignedIntValue < minimum) {
        if (error) *error = [NSString stringWithFormat:@"LHDC-V has no negotiated bitrate that fits media MTU %u", outMTU];
        return nil;
    }
    _bits = (uint32_t)configuration.bitsPerSample;
    _lowLatency = [configuration.parameters[@"lowLatency"] boolValue];
    _guardKey = [guardKey copy];
    _lastPacketSeconds = 0.010;
    _encoder = lhdcv5_enc_new(LHDC_VERSION_1);
    if (!_encoder) {
        if (error) *error = @"Failed to allocate the LHDC-V encoder";
        return nil;
    }
    int32_t status = lhdcv5_enc_init_encoder(_encoder, _rate, _bits, LHDC_QUALITY_LOW0, _payloadMTU,
                                           _lowLatency ? LHDC_ENC_INTERVAL_10MS : LHDC_ENC_INTERVAL_20MS);
    if (status == LHDC_FRET_SUCCESS) status = lhdcv5_enc_get_block_size(_encoder, &_frames);
    uint32_t bitrate = _mtuBitrates[tier].unsignedIntValue;
    if ([configuration.parameters[@"adaptive"] boolValue]) {
        bitrate = MAX(minimum, MIN(bitrate, 400u));
    }
    if (status == LHDC_FRET_SUCCESS) status = lhdcv5_enc_set_bitrate_kbps(_encoder, bitrate);
    if (status != LHDC_FRET_SUCCESS) {
        if (error) *error = [NSString stringWithFormat:@"Failed to open LHDC-V encoder (%d)", status];
        return nil;
    }
    atomic_init(&_bitrate, bitrate);
    if (![self applyConfiguration:configuration]) {
        if (error) *error = @"Could not apply the LHDC-V bitrate configuration";
        return nil;
    }
    _packet = [NSMutableData dataWithLength:headerLength + _payloadMTU];
    if (_bits == 16) _pcm16 = [NSMutableData dataWithLength:_frames * 4];
    return self;
}

- (void)dealloc {
    lhdcv5_enc_free(_encoder);
}

- (size_t)framesPerCall { return _frames; }

- (double)bitrateKbps {
    return atomic_load_explicit(&_bitrate, memory_order_relaxed);
}

- (BOOL)setEncodingBitrate:(uint32_t)bitrate {
    if (bitrate == atomic_load_explicit(&_bitrate, memory_order_relaxed)) return YES;
    // The C encoder finishes any buffered packet before using the new frame size.
    if (lhdcv5_enc_set_bitrate_kbps(_encoder, bitrate) != LHDC_FRET_SUCCESS) return NO;
    atomic_store_explicit(&_bitrate, bitrate, memory_order_relaxed);
    return YES;
}

- (void)tickAdaptiveBitrate:(double)dt queueDepth:(NSUInteger)depth {
    if (!_adapter || _adaptiveError) return;
    // Express backlog in 10 ms units so changing the number of frames per RTP packet
    // cannot double the apparent congestion. Isolated Core Audio bursts should not lock out a bitrate.
    NSUInteger backlog = (NSUInteger)floor(depth * _lastPacketSeconds / 0.010 + 0.0001);
    _backlogSeconds = backlog >= 3 ? _backlogSeconds + dt : 0;
    double confirmation = backlog >= 6 ? 0.060 : 0.125;
    NSUInteger sustainedBacklog = _backlogSeconds >= confirmation ? backlog : 0;
    if ([_adapter updateWithDepth:sustainedBacklog seconds:dt] &&
        ![self setEncodingBitrate:_adaptiveBitrates[_adapter.tier].unsignedIntValue]) {
        _adaptiveError = @"LHDC-V failed to change adaptive encoding bitrate";
    }
}

- (void)braceFor:(double)seconds {
    [_adapter braceFor:seconds];
}

- (BOOL)applyConfiguration:(CodecConfiguration *)configuration {
    if (configuration.sampleRate != _rate || configuration.bitsPerSample != (int)_bits ||
        [configuration.parameters[@"lowLatency"] boolValue] != _lowLatency) return NO;
    uint32_t minimum = [configuration.parameters[@"minimumKbps"] unsignedIntValue];
    NSUInteger topTier = FirstTierAtMost(_mtuBitrates, configuration.nominalKbps);
    if (topTier == NSNotFound || _mtuBitrates[topTier].unsignedIntValue < minimum) return NO;
    if (![configuration.parameters[@"adaptive"] boolValue]) {
        if (![self setEncodingBitrate:_mtuBitrates[topTier].unsignedIntValue]) return NO;
        _adapter = nil;
        _adaptiveBitrates = nil;
        _backlogSeconds = 0;
        _adaptiveError = nil;
        return YES;
    }

    BitrateAdapter *adapter = _adapter;
    NSArray<NSNumber *> *bitrates = _adaptiveBitrates;
    if (!adapter || _adaptiveMinimum != minimum) {
        // The replacement reads the lockout state by key when it is created: store the current one first
        [adapter saveGuard];
        NSUInteger belowFloor = FirstTierAtMost(_mtuBitrates, (double)minimum - 1);
        NSUInteger count = belowFloor == NSNotFound ? _mtuBitrates.count : belowFloor;
        bitrates = [_mtuBitrates subarrayWithRange:NSMakeRange(0, count)];
        // Index into the whole MTU-fitting ladder, keeping the saved backoff if the user changes the cap.
        NSUInteger startTier = FirstTierAtMost(bitrates, self.bitrateKbps);
        if (startTier == NSNotFound) startTier = count - 1;
        adapter = [[BitrateAdapter alloc] initWithName:@"LHDC-V" tierKbps:bitrates
                                           startTier:(int)MAX(topTier, startTier) key:_guardKey];
        adapter.raiseInterval = 4;
        // Measured on realme Buds Air8 (18 Dec 2026): with 4 s raises the link showed a tier failing 4 to 10 s after the raise,
        // outside the default 3 s window, so nothing was ever locked out and the bitrate sawed 525 ↔ 850 every 30 s; and each
        // fall cascaded 850 → 825 → 800 → 700 → 550 → 510 → 400 in 2.5 s because one tier saves only a few percent
        adapter.probeFailInterval = 12;
        adapter.dropFraction = 0.80;
        adapter.dropTwoFraction = 0.65;
        adapter.dropInterval = 1.0;
        adapter.emergencyDepth = 10;
        adapter.recoverInterval = 2;
        adapter.backoffPerTier = YES;
        adapter.backoffCap = 120;
    }
    int targetTier = MAX(adapter.tier, (int)topTier);
    if (![self setEncodingBitrate:bitrates[targetTier].unsignedIntValue]) return NO;
    adapter.topTier = (int)topTier;
    _adapter = adapter;
    _adaptiveBitrates = bitrates;
    _adaptiveMinimum = minimum;
    _adaptiveError = nil;
    return YES;
}

- (NSArray<NSData *> *)encode:(const uint8_t *)pcm error:(NSString **)error {
    if (_adaptiveError) {
        if (error) *error = _adaptiveError;
        return nil;
    }
    if (_pcm16) {
        uint8_t *packed = _pcm16.mutableBytes;
        for (size_t i = 0; i < _frames * 2; i++) {
            packed[2 * i] = pcm[3 * i + 1];
            packed[2 * i + 1] = pcm[3 * i + 2];
        }
        pcm = packed;
    }
    uint8_t *packet = _packet.mutableBytes;
    size_t headerLength = kRTPHeaderBytes + kLhdcPayloadHeaderBytes;
    uint32_t written = 0, frames = 0;
    int32_t status = lhdcv5_enc_encode(_encoder, pcm, _frames * (_bits / 8) * 2,
                                      packet + headerLength, _payloadMTU, &written, &frames);
    if (status != LHDC_FRET_SUCCESS || (written && (frames == 0 || frames > 63))) {
        if (error) *error = [NSString stringWithFormat:@"LHDC-V encoding error (%d, %u frames)", status, frames];
        return nil;
    }
    if (!written) return @[];

    A2DPWriteRTPHeader(packet, _rtpSequence, _rtpTimestamp, kLhdcSSRC, NO);
    packet[kRTPHeaderBytes] = (uint8_t)(frames << 2);
    packet[kRTPHeaderBytes + 1] = (uint8_t)_rtpSequence++;
    _rtpTimestamp += frames * _frames;
    _lastPacketSeconds = (double)(frames * _frames) / _rate;
    return @[[NSData dataWithBytes:packet length:headerLength + written]];
}
@end

id<A2DPEncoder> A2DPOpenLHDCEncoder(CodecConfiguration *configuration, uint16_t outMTU, CodecOptions *options, NSString **error) {
    return [[LHDCV5Encoder alloc] initWithConfiguration:configuration outMTU:outMTU
                                               guardKey:A2DPGuardKey(configuration.codec, options) error:error];
}
