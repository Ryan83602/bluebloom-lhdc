// Android's LHDC packet format: RTP, then flags/frame count and an 8-bit packet sequence.
#import "LegacyLhdcEncoder.h"
#include <lhdc/encoder/v4/lhdcBT.h>

static const size_t kLHDCHeaderBytes = 2;
static const size_t kEncodedCapacity = 4096;  // The library accepts an encoding MTU of at most 4095.
static const NSInteger kLegacyV2 = 1;
static const NSInteger kLLAC = 4;

enum { kFragmented = 0x80, kFirstFragment = 0x40, kLastFragment = 0x20, kFrameCountShift = 2 };

@interface LegacyLHDCEncoder : NSObject <A2DPEncoder>
- (instancetype)initWithConfiguration:(CodecConfiguration *)configuration outMTU:(uint16_t)outMTU
                                error:(NSString **)error;
@end

@implementation LegacyLHDCEncoder {
    HANDLE_LHDC_BT _encoder;
    size_t _framesPerCall;
    size_t _payloadCapacity;
    int _bitsPerSample;
    uint8_t _latency;
    BOOL _singleFrame;
    NSMutableData *_convertedPCM;
    NSMutableData *_encoded;
}

@synthesize framesPerCall = _framesPerCall;
@synthesize rtpSequence = _rtpSequence;
@synthesize rtpTimestamp = _rtpTimestamp;

- (instancetype)initWithConfiguration:(CodecConfiguration *)configuration outMTU:(uint16_t)outMTU
                                error:(NSString **)error {
    if (!(self = [super init])) return nil;
    const size_t headerSize = kRTPHeaderBytes + kLHDCHeaderBytes;
    NSInteger version = [configuration.parameters[@"version"] integerValue];
    NSInteger quality = [configuration.parameters[@"quality"] integerValue];
    int rate = (int)configuration.sampleRate;
    _bitsPerSample = configuration.bitsPerSample;
    if (outMTU < headerSize + 64 || version < kLegacyV2 || version > kLLAC || quality < 0 || quality > 7 ||
        (_bitsPerSample != 16 && _bitsPerSample != 24)) {
        if (error) *error = @"Invalid LHDC format, bitrate tier, or media MTU";
        return nil;
    }

    _encoder = lhdcBT_get_handle((int)version);
    _singleFrame = version == kLegacyV2;
    _latency = version == kLLAC ? 1 : 0;
    _payloadCapacity = outMTU - headerSize;
    // Keep the full frame budget even on links where the frame must be fragmented. At 44.1 kHz and
    // 900 kbps, a 512-sample V2 frame needs roughly 1307 bytes and a V3/V4 frame needs half that.
    size_t minFrameBudget = _singleFrame ? 1310 : 656;
    int encodingMTU = (int)MIN(MAX(_payloadCapacity, minFrameBudget), kEncodedCapacity - 1);
    if (!_encoder || lhdcBT_init_encoder(_encoder, rate, _bitsPerSample, (int)quality, 0, 0, encodingMTU, 10) < 0) {
        if (error) *error = @"Could not initialize the LHDC encoder for this configuration";
        return nil;
    }
    int frames = lhdcBT_get_block_Size(_encoder);
    if (frames <= 0 || frames > 512) {
        if (error) *error = @"LHDC encoder returned an invalid PCM block size";
        return nil;
    }
    _framesPerCall = (size_t)frames;
    _convertedPCM = [NSMutableData dataWithLength:_framesPerCall * (_bitsPerSample == 16 ? 4 : 6)];
    _encoded = [NSMutableData dataWithLength:kEncodedCapacity];
    return self;
}

- (void)dealloc {
    if (_encoder) lhdcBT_free_handle(_encoder);
}

- (double)bitrateKbps {
    return lhdcBT_get_bitrate(_encoder) / 1000.0;
}

- (NSArray<NSData *> *)encode:(const uint8_t *)pcm error:(NSString **)error {
    uint8_t *input = _convertedPCM.mutableBytes;
    if (_bitsPerSample == 16) {
        for (size_t sample = 0; sample < _framesPerCall * 2; sample++) {
            input[2 * sample] = pcm[3 * sample + 1];
            input[2 * sample + 1] = pcm[3 * sample + 2];
        }
    } else {
        memcpy(input, pcm, _convertedPCM.length);
    }

    uint8_t *encoded = _encoded.mutableBytes;
    uint32_t length = 0, frames = 0;
    int result;
    if (_singleFrame) {
        result = lhdcBT_encode(_encoder, input, encoded);
        if (result > 0) {
            length = (uint32_t)result;
            frames = 1;
        }
    } else {
        result = lhdcBT_encodeV3(_encoder, input, encoded, &length, &frames);
    }
    if (result < 0 || length > _encoded.length || (length && (!frames || frames > 7))) {
        if (error) *error = [NSString stringWithFormat:@"LHDC encoding failed (%d, %u bytes, %u frames)", result, length, frames];
        return nil;
    }
    if (!length) return @[];

    const size_t headerSize = kRTPHeaderBytes + kLHDCHeaderBytes;
    NSMutableArray<NSData *> *packets = [NSMutableArray array];
    for (size_t offset = 0; offset < length; offset += _payloadCapacity) {
        size_t count = MIN(_payloadCapacity, length - offset);
        NSMutableData *packet = [NSMutableData dataWithLength:headerSize + count];
        uint8_t *bytes = packet.mutableBytes;
        uint8_t flags = _latency;
        if (length > _payloadCapacity) {
            flags |= kFragmented;
            if (offset == 0) flags |= kFirstFragment;
            if (offset + count == length) flags |= kLastFragment;
        }
        if (offset == 0) flags |= (uint8_t)(frames << kFrameCountShift);
        A2DPWriteRTPHeader(bytes, _rtpSequence, _rtpTimestamp, 1, NO);
        bytes[kRTPHeaderBytes] = flags;
        bytes[kRTPHeaderBytes + 1] = (uint8_t)_rtpSequence++;
        memcpy(bytes + headerSize, encoded + offset, count);
        [packets addObject:packet];
    }
    _rtpTimestamp += (uint32_t)(_framesPerCall * frames);
    return packets;
}
@end

id<A2DPEncoder> A2DPOpenLegacyLHDCEncoder(CodecConfiguration *configuration, uint16_t outMTU, NSString **error) {
    return [[LegacyLHDCEncoder alloc] initWithConfiguration:configuration outMTU:outMTU error:error];
}
