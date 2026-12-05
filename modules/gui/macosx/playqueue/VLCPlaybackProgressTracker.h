/*****************************************************************************
 * VLCPlaybackProgressTracker.h: MacOS X interface module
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

#import <Foundation/Foundation.h>

#import <vlc_common.h>
#import <vlc_player.h>

NS_ASSUME_NONNULL_BEGIN

/**
 * Persists the playback progress of the current media into the media library
 * database while it is playing.
 *
 * The core player only writes the progress to the media library once the
 * media stops. This tracker additionally saves it periodically during
 * playback, whenever playback gets paused and when the application quits, so
 * that the progress survives crashes and force-quits as well.
 *
 * Only media already known to the media library as videos are updated, the
 * core keeps being responsible for registering new media and for handling the
 * end of playback (which marks a media as watched).
 */
@interface VLCPlaybackProgressTracker : NSObject

/// Interval between two progress saves while playing, in seconds
@property (class, readonly) NSTimeInterval saveInterval;

- (instancetype)initWithPlayer:(vlc_player_t *)player NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// To be called on the main thread whenever the player state changes
- (void)playerStateChanged:(enum vlc_player_state)state;

/// Saves the current progress synchronously and stops tracking
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
