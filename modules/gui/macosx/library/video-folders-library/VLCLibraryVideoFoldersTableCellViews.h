/*****************************************************************************
 * VLCLibraryVideoFoldersTableCellViews.h: MacOS X interface module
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

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class VLCLibraryVideoFoldersEntry;

/// Thumbnail of a video, loaded asynchronously through the library image cache
@interface VLCLibraryVideoFoldersThumbnailCellView : NSTableCellView
- (void)configureWithEntry:(VLCLibraryVideoFoldersEntry *)entry;
@end

/// File name with the containing folder below it
@interface VLCLibraryVideoFoldersNameCellView : NSTableCellView
- (void)configureWithEntry:(VLCLibraryVideoFoldersEntry *)entry;
@end

/// Single line of (optionally secondary-styled) text
@interface VLCLibraryVideoFoldersTextCellView : NSTableCellView
- (void)configureWithString:(NSString *)string secondary:(BOOL)secondary;
@end

/// Watching progress bar with a percentage label below it
@interface VLCLibraryVideoFoldersProgressCellView : NSTableCellView
- (void)configureWithEntry:(VLCLibraryVideoFoldersEntry *)entry;
@end

NS_ASSUME_NONNULL_END
