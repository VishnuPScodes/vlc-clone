/*****************************************************************************
 * VLCLibraryVideoFoldersViewController.h: MacOS X interface module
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

#import "library/VLCLibraryAbstractMediaLibrarySegmentViewController.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * "Video Library" section of the library window.
 *
 * Lists every video found in the folders monitored by the media library, with
 * its duration and watching progress, and lets the user manage those folders.
 * All data (folders, videos, playback progress) is persisted by the media
 * library database; playback goes through the regular play queue and player.
 */
@interface VLCLibraryVideoFoldersViewController : VLCLibraryAbstractMediaLibrarySegmentViewController

- (void)presentVideoFoldersView;

@end

NS_ASSUME_NONNULL_END
