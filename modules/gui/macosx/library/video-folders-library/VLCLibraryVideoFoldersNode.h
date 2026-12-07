/*****************************************************************************
 * VLCLibraryVideoFoldersNode.h: MacOS X interface module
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

#import "library/video-folders-library/VLCLibraryVideoFoldersEntry.h"

NS_ASSUME_NONNULL_BEGIN

@class VLCMediaLibraryEntryPoint;

/**
 * An item of the Video Library grid: either a folder (a library folder at the
 * top level, or one of its subfolders) or a video.
 */
@interface VLCLibraryVideoFoldersNode : NSObject

@property (readonly) BOOL isFolder;

/// Folder nodes: absolute path of the folder
@property (readonly, nullable) NSString *folderPath;
/// Folder nodes: library folder, only set for top-level folders
@property (readonly, nullable) VLCMediaLibraryEntryPoint *libraryFolder;
@property (readonly) BOOL folderIsUnavailable;
/// Folder nodes: number of videos inside the folder and all its subfolders
@property (readonly) NSUInteger videoCount;
@property (readonly) NSUInteger completedCount;
@property (readonly) NSUInteger inProgressCount;
/// Folder nodes: average watched fraction of the videos inside
@property (readonly) double watchedFraction;

/// Video nodes
@property (readonly, nullable) VLCLibraryVideoFoldersEntry *entry;

@property (readonly) NSString *displayName;
/// Stable identifier, used to keep the selection across reloads
@property (readonly) NSString *identifier;

/**
 * Builds the content of a folder.
 *
 * @param path folder to list, nil for the top level (the library folders)
 * @param searchString when not empty, all the matching videos inside the
 *        folder and its subfolders are returned instead, without folders
 * @return folders first (sorted by name), then videos (sorted as requested)
 */
+ (NSArray<VLCLibraryVideoFoldersNode *> *)nodesAtPath:(nullable NSString *)path
                                           withEntries:(NSArray<VLCLibraryVideoFoldersEntry *> *)entries
                                        libraryFolders:(NSArray<VLCMediaLibraryEntryPoint *> *)libraryFolders
                                                filter:(VLCLibraryVideoFoldersFilter)filter
                                          searchString:(nullable NSString *)searchString
                                               sortKey:(NSString *)sortKey
                                             ascending:(BOOL)ascending;

/// Absolute, standardized path of a library folder, nil if it is not a local folder
+ (nullable NSString *)pathOfLibraryFolder:(VLCMediaLibraryEntryPoint *)libraryFolder;

/// Whether path is folderPath itself or inside it
+ (BOOL)path:(NSString *)path isWithinFolder:(NSString *)folderPath;

@end

NS_ASSUME_NONNULL_END
