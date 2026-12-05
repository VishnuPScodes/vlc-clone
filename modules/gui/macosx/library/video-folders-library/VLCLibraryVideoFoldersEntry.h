/*****************************************************************************
 * VLCLibraryVideoFoldersEntry.h: MacOS X interface module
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

NS_ASSUME_NONNULL_BEGIN

@class VLCMediaLibraryMediaItem;

typedef NS_ENUM(NSInteger, VLCLibraryVideoWatchState) {
    VLCLibraryVideoWatchStateNotStarted = 0,
    VLCLibraryVideoWatchStateInProgress,
    VLCLibraryVideoWatchStateCompleted,
};

typedef NS_ENUM(NSInteger, VLCLibraryVideoFoldersFilter) {
    VLCLibraryVideoFoldersFilterAll = 0,
    VLCLibraryVideoFoldersFilterNotStarted,
    VLCLibraryVideoFoldersFilterInProgress,
    VLCLibraryVideoFoldersFilterCompleted,
};

extern NSString * const VLCLibraryVideoFoldersSortKeyName;
extern NSString * const VLCLibraryVideoFoldersSortKeyDuration;
extern NSString * const VLCLibraryVideoFoldersSortKeyLastWatched;
extern NSString * const VLCLibraryVideoFoldersSortKeyProgress;

/**
 * Immutable, display-ready snapshot of a video known to the media library.
 * The watching progress itself is stored by the media library database.
 */
@interface VLCLibraryVideoFoldersEntry : NSObject

- (instancetype)initWithMediaItem:(VLCMediaLibraryMediaItem *)mediaItem NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (readonly) VLCMediaLibraryMediaItem *mediaItem;
@property (readonly) int64_t libraryID;
@property (readonly, nullable) NSURL *fileURL;
@property (readonly) NSString *fileName;
@property (readonly) NSString *folderPath;
@property (readonly) int64_t durationMilliseconds;
@property (readonly) NSString *durationString;
@property (readonly) VLCLibraryVideoWatchState watchState;
/// 0 to 1. 1 for completed media.
@property (readonly) double watchedFraction;
@property (readonly) NSString *progressString;
@property (readonly, nullable) NSDate *lastWatchedDate;
@property (readonly) NSString *lastWatchedString;

- (BOOL)matchesFilter:(VLCLibraryVideoFoldersFilter)filter;
- (BOOL)matchesSearchString:(nullable NSString *)searchString;
/// Whether the underlying file can currently be found on disk
- (BOOL)fileIsReachable;

+ (NSArray<NSSortDescriptor *> *)sortDescriptorsForKey:(NSString *)key ascending:(BOOL)ascending;

@end

NS_ASSUME_NONNULL_END
