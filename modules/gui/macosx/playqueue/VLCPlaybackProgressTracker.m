/*****************************************************************************
 * VLCPlaybackProgressTracker.m: MacOS X interface module
 *****************************************************************************
 * Copyright (C) 2026 VLC authors and VideoLAN
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston MA 02110-1301, USA.
 *****************************************************************************/

#import "VLCPlaybackProgressTracker.h"

#import <vlc_input_item.h>
#import <vlc_media_library.h>

#import "main/VLCMain.h"

/* Progress values above this threshold are not saved periodically: reaching
 * the end of the media is handled by the core when playback stops, which lets
 * the media library mark the media as watched exactly once. */
static const double VLCPlaybackProgressTrackerEndThreshold = .95;

@interface VLCPlaybackProgressTracker ()
{
    vlc_player_t *_p_player;
    dispatch_queue_t _saveQueue;
    NSTimer *_saveTimer;
    BOOL _invalidated;
}
@end

@implementation VLCPlaybackProgressTracker

+ (NSTimeInterval)saveInterval
{
    return 10.;
}

- (instancetype)initWithPlayer:(vlc_player_t *)player
{
    NSParameterAssert(player != NULL);
    self = [super init];
    if (self) {
        _p_player = player;
        _saveQueue = dispatch_queue_create("org.videolan.vlc.playbackprogresstracker",
                                           DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)dealloc
{
    [_saveTimer invalidate];
}

- (void)playerStateChanged:(enum vlc_player_state)state
{
    if (_invalidated) {
        return;
    }

    switch (state) {
        case VLC_PLAYER_STATE_PLAYING:
            [self startTimer];
            break;
        case VLC_PLAYER_STATE_PAUSED:
            [self stopTimer];
            [self saveCurrentProgressSynchronously:NO];
            break;
        default:
            /* stopping and stopped are handled by the core */
            [self stopTimer];
            break;
    }
}

- (void)invalidate
{
    if (_invalidated) {
        return;
    }
    [self stopTimer];
    [self saveCurrentProgressSynchronously:YES];
    _invalidated = YES;
}

- (void)startTimer
{
    if (_saveTimer != nil) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    _saveTimer = [NSTimer timerWithTimeInterval:VLCPlaybackProgressTracker.saveInterval
                                        repeats:YES
                                          block:^(NSTimer * const __unused timer) {
        [weakSelf saveCurrentProgressSynchronously:NO];
    }];
    _saveTimer.tolerance = 1.;
    [NSRunLoop.mainRunLoop addTimer:_saveTimer forMode:NSRunLoopCommonModes];
}

- (void)stopTimer
{
    [_saveTimer invalidate];
    _saveTimer = nil;
}

- (void)saveCurrentProgressSynchronously:(BOOL)synchronously
{
    vlc_player_t * const player = _p_player;

    vlc_player_Lock(player);
    input_item_t * const currentMedia = vlc_player_HoldCurrentMedia(player);
    const double position = vlc_player_GetPosition(player);
    const vlc_tick_t length = vlc_player_GetLength(player);
    vlc_player_Unlock(player);

    if (currentMedia == NULL) {
        return;
    }
    if (position <= 0. || position >= VLCPlaybackProgressTrackerEndThreshold || length <= 0) {
        input_item_Release(currentMedia);
        return;
    }

    dispatch_block_t const saveBlock = ^{
        vlc_medialibrary_t * const p_ml = vlc_ml_instance_get(getIntf());
        if (p_ml != NULL) {
            vlc_mutex_lock(&currentMedia->lock);
            char * const mrl = currentMedia->psz_uri != NULL ? strdup(currentMedia->psz_uri) : NULL;
            vlc_mutex_unlock(&currentMedia->lock);

            if (mrl != NULL) {
                vlc_ml_media_t * const p_media = vlc_ml_get_media_by_mrl(p_ml, mrl);
                if (p_media != NULL) {
                    if (p_media->i_type == VLC_ML_MEDIA_TYPE_VIDEO) {
                        vlc_ml_media_update_progress(p_ml, p_media->i_id, position);
                    }
                    vlc_ml_release(p_media);
                }
                free(mrl);
            }
        }
        input_item_Release(currentMedia);
    };

    if (synchronously) {
        dispatch_sync(_saveQueue, saveBlock);
    } else {
        dispatch_async(_saveQueue, saveBlock);
    }
}

@end
