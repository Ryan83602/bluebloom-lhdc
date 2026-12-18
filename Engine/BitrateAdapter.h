// BitrateAdapter: moves up and down between a few bitrate tiers (tier 0 is the highest) by send queue depth, for codecs without built-in adaptive bitrate (SBC, AAC and codec plugins;
// LDAC uses libldac's own ABR). Before each encode the encoder feeds in the queue depth once (packets, MediaStreamer queueDepth, normally 0;
// the streamer reports 0 for the first second after the stream opens or resumes from pause) and the audio duration of that encode, and changes encoding parameters when the tier changes.
// A backlog of ≥3 packets (about 50 ms) drops one tier and ≥6 packets drops two, with 0.5 seconds between drops.
// By default a tier is raised after 8 seconds without backlog, or 15 seconds in slow recovery mode.
// Raise backoff follows LDAC (ldac_a2dp.h ldac_abr_guard): if a raise drops back within 3 seconds, that tier is locked out, starting at 30 seconds, doubling on each failure, up to 300 seconds;
// holding at that tier or higher for 30 seconds resets it. Slow recovery (A2DPSlowRecoveryCached: 2.4 GHz Wi-Fi, a Bluetooth LE pointer, or the slow-abr experiment)
// raises after 15 s, counts a drop within 12 s of a raise as failed, and locks out for 120 s doubling up to 600 s (reset after 60 s). Backoff state is kept across instances by key (reused when the stream reopens after idle suspend or after reconfiguring), and the lockout time has the wall-clock gap deducted.
// Used only on the streaming queue.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BitrateAdapter : NSObject
// name is for logging; tierKbps is each tier's bitrate (high to low); start is the starting tier; key distinguishes backoff state (usually codec ID + device address)
- (instancetype)initWithName:(NSString *)name tierKbps:(NSArray<NSNumber *> *)tierKbps startTier:(int)start key:(NSString *)key;
@property (nonatomic, readonly) int tier;
@property (nonatomic, readonly) double kbps;
// Highest allowed tier (media channel MTU, the limit recorded for these headphones); if the current tier is higher, drop to it immediately
@property (nonatomic) int topTier;
// Seconds without backlog before probing the next tier. Zero uses the default. Slow recovery doubles a custom interval.
@property (nonatomic) double raiseInterval;
// A drop this many seconds after a raise still counts as that raise failing (locks the tier out). Zero uses the default (3 s,
// or 12 s in slow recovery). For ladders with close tiers and a short raise interval, where the backlog from a tier the link
// cannot hold shows up later than 3 s and the bitrate would otherwise saw up and down without ever locking anything out
@property (nonatomic) double probeFailInterval;
// Drop by bitrate instead of by tier count: on a backlog go to the first tier at or below this fraction of the current bitrate
// (dropFraction for a backlog of 3 to 5 packets, dropTwoFraction for 6 or more). Zero keeps one or two tiers. With close tiers
// a one tier drop saves a few percent, the backlog keeps growing and the drops cascade far below what the link can hold
@property (nonatomic) double dropFraction;
@property (nonatomic) double dropTwoFraction;
// Seconds to wait after a drop before dropping again (the backlog needs time to drain). Zero uses the default 0.5 s
@property (nonatomic) double dropInterval;
// With dropInterval longer than the default: drop again after only 0.25 s when the backlog has reached this many packets and
// is still growing since the last drop (the cut was not enough and the headphones' buffer is about to run dry). Zero is off
@property (nonatomic) NSUInteger emergencyDepth;
// Seconds without backlog before going back up one tier while still below the tier the bitrate fell from (or below a locked
// out tier): those tiers held before, so they need less proof than a fresh probe. Zero uses raiseInterval. Doubled in slow recovery
@property (nonatomic) double recoverInterval;
// Lockout per tier: the lockout time doubles only when the same bitrate fails again; a different tier failing starts over at
// the initial 30 s. Without it one bad minute at 900 makes an unrelated failure at 700 wait 240 s
@property (nonatomic) BOOL backoffPerTier;
// Longest lockout outside slow recovery. Zero uses the default 300 s
@property (nonatomic) double backoffCap;
// Store the backoff state under the key now (also done on dealloc): for a replacement created while this instance is still alive
- (void)saveGuard;
// Feed one queue depth; returns YES if the tier changed
- (BOOL)updateWithDepth:(NSUInteger)depth seconds:(double)seconds;
// Jump to a tier (when switching from a fixed tier to adaptive, continue from the current tier); not counted as a trial raise
- (void)jumpToTier:(int)tier;
// Ahead of radio activity known to be coming (macOS scans for nearby devices for about 15 s when the user comes back to the Mac):
// at the next update, drop one tier and stay at or below it for this long. Not counted as congestion, so no tier is locked out.
// Any queue
- (void)braceFor:(double)seconds;
@end

NS_ASSUME_NONNULL_END
