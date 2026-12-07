/*****************************************************************************
 * VLCLibraryVideoFoldersNode.m: MacOS X interface module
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

#import "VLCLibraryVideoFoldersNode.h"

#import "library/VLCLibraryDataTypes.h"

@interface VLCLibraryVideoFoldersNode ()
@property (readwrite) BOOL isFolder;
@property (readwrite, nullable) NSString *folderPath;
@property (readwrite, nullable) VLCMediaLibraryEntryPoint *libraryFolder;
@property (readwrite) BOOL folderIsUnavailable;
@property (readwrite) NSUInteger videoCount;
@property (readwrite) NSUInteger completedCount;
@property (readwrite) NSUInteger inProgressCount;
@property (readwrite) double watchedFraction;
@property (readwrite, nullable) VLCLibraryVideoFoldersEntry *entry;
@property (readwrite) NSString *displayName;
@property (readwrite) NSString *identifier;
@end

@implementation VLCLibraryVideoFoldersNode

+ (nullable NSString *)pathOfLibraryFolder:(VLCMediaLibraryEntryPoint *)libraryFolder
{
    NSURL * const url = [NSURL URLWithString:libraryFolder.MRL];
    if (url == nil || !url.isFileURL) {
        return nil;
    }
    NSString * const path = url.URLByStandardizingPath.path;
    return path.length > 0 ? path : nil;
}

+ (BOOL)path:(NSString *)path isWithinFolder:(NSString *)folderPath
{
    if ([path isEqualToString:folderPath]) {
        return YES;
    }
    NSString * const prefix = [folderPath hasSuffix:@"/"] ? folderPath : [folderPath stringByAppendingString:@"/"];
    return [path hasPrefix:prefix];
}

+ (NSString *)directoryOfEntry:(VLCLibraryVideoFoldersEntry *)entry
{
    NSURL * const fileURL = entry.fileURL;
    if (fileURL == nil || !fileURL.isFileURL) {
        return @"";
    }
    return fileURL.URLByStandardizingPath.path.stringByDeletingLastPathComponent ?: @"";
}

+ (instancetype)videoNodeWithEntry:(VLCLibraryVideoFoldersEntry *)entry
{
    VLCLibraryVideoFoldersNode * const node = [[VLCLibraryVideoFoldersNode alloc] init];
    node.isFolder = NO;
    node.entry = entry;
    node.displayName = entry.fileName;
    node.identifier = [NSString stringWithFormat:@"video:%lld", entry.libraryID];
    node.videoCount = 1;
    node.watchedFraction = entry.watchedFraction;
    return node;
}

+ (instancetype)folderNodeWithPath:(NSString *)path
                     libraryFolder:(nullable VLCMediaLibraryEntryPoint *)libraryFolder
                           entries:(NSArray<VLCLibraryVideoFoldersEntry *> *)entriesInside
{
    VLCLibraryVideoFoldersNode * const node = [[VLCLibraryVideoFoldersNode alloc] init];
    node.isFolder = YES;
    node.folderPath = path;
    node.libraryFolder = libraryFolder;
    node.folderIsUnavailable = libraryFolder != nil && !libraryFolder.isPresent;
    node.displayName = path.lastPathComponent.length > 0 ? path.lastPathComponent : path;
    node.identifier = [@"folder:" stringByAppendingString:path];

    double fractionSum = 0.;
    NSUInteger completed = 0;
    NSUInteger inProgress = 0;
    for (VLCLibraryVideoFoldersEntry * const entry in entriesInside) {
        fractionSum += entry.watchedFraction;
        if (entry.watchState == VLCLibraryVideoWatchStateCompleted) {
            completed++;
        } else if (entry.watchState == VLCLibraryVideoWatchStateInProgress) {
            inProgress++;
        }
    }
    node.videoCount = entriesInside.count;
    node.completedCount = completed;
    node.inProgressCount = inProgress;
    node.watchedFraction = entriesInside.count > 0 ? fractionSum / entriesInside.count : 0.;
    return node;
}

+ (NSArray<VLCLibraryVideoFoldersNode *> *)nodesAtPath:(NSString *)path
                                           withEntries:(NSArray<VLCLibraryVideoFoldersEntry *> *)entries
                                        libraryFolders:(NSArray<VLCMediaLibraryEntryPoint *> *)libraryFolders
                                                filter:(VLCLibraryVideoFoldersFilter)filter
                                          searchString:(NSString *)searchString
                                               sortKey:(NSString *)sortKey
                                             ascending:(BOOL)ascending
{
    NSArray<NSSortDescriptor *> * const videoSortDescriptors =
        [VLCLibraryVideoFoldersEntry sortDescriptorsForKey:sortKey ascending:ascending];
    NSComparator const folderComparator = ^NSComparisonResult(VLCLibraryVideoFoldersNode * const a,
                                                             VLCLibraryVideoFoldersNode * const b) {
        return [a.displayName localizedStandardCompare:b.displayName];
    };

    NSString * const trimmedSearch =
        [searchString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];

    /* Search: every matching video below the current folder, no folders */
    if (trimmedSearch.length > 0) {
        NSMutableArray<VLCLibraryVideoFoldersEntry *> * const matches = [NSMutableArray array];
        for (VLCLibraryVideoFoldersEntry * const entry in entries) {
            if (path != nil && ![self path:[self directoryOfEntry:entry] isWithinFolder:path]) {
                continue;
            }
            if ([entry matchesFilter:filter] && [entry matchesSearchString:trimmedSearch]) {
                [matches addObject:entry];
            }
        }
        NSMutableArray<VLCLibraryVideoFoldersNode *> * const nodes = [NSMutableArray arrayWithCapacity:matches.count];
        for (VLCLibraryVideoFoldersEntry * const entry in [matches sortedArrayUsingDescriptors:videoSortDescriptors]) {
            [nodes addObject:[self videoNodeWithEntry:entry]];
        }
        return nodes.copy;
    }

    /* Top level: one folder per library folder */
    if (path == nil) {
        NSMutableArray<VLCLibraryVideoFoldersNode *> * const folders = [NSMutableArray array];
        NSMutableSet<NSString *> * const seenPaths = [NSMutableSet set];
        for (VLCMediaLibraryEntryPoint * const libraryFolder in libraryFolders) {
            NSString * const folderPath = [self pathOfLibraryFolder:libraryFolder];
            if (folderPath == nil || [seenPaths containsObject:folderPath]) {
                continue;
            }
            [seenPaths addObject:folderPath];
            NSMutableArray<VLCLibraryVideoFoldersEntry *> * const inside = [NSMutableArray array];
            for (VLCLibraryVideoFoldersEntry * const entry in entries) {
                if ([self path:[self directoryOfEntry:entry] isWithinFolder:folderPath]) {
                    [inside addObject:entry];
                }
            }
            [folders addObject:[self folderNodeWithPath:folderPath libraryFolder:libraryFolder entries:inside]];
        }
        return [folders sortedArrayUsingComparator:folderComparator];
    }

    /* Inside a folder: its subfolders containing matching videos, then its own videos */
    NSString * const prefix = [path hasSuffix:@"/"] ? path : [path stringByAppendingString:@"/"];
    NSMutableDictionary<NSString *, NSMutableArray<VLCLibraryVideoFoldersEntry *> *> * const subfolderEntries =
        [NSMutableDictionary dictionary];
    NSMutableArray<VLCLibraryVideoFoldersEntry *> * const videos = [NSMutableArray array];

    for (VLCLibraryVideoFoldersEntry * const entry in entries) {
        NSString * const directory = [self directoryOfEntry:entry];
        if ([directory isEqualToString:path]) {
            if ([entry matchesFilter:filter]) {
                [videos addObject:entry];
            }
            continue;
        }
        if (![directory hasPrefix:prefix]) {
            continue;
        }
        NSString * const relative = [directory substringFromIndex:prefix.length];
        NSString * const firstComponent = [relative componentsSeparatedByString:@"/"].firstObject;
        if (firstComponent.length == 0) {
            continue;
        }
        NSString * const subfolderPath = [prefix stringByAppendingString:firstComponent];
        NSMutableArray<VLCLibraryVideoFoldersEntry *> *bucket = subfolderEntries[subfolderPath];
        if (bucket == nil) {
            bucket = [NSMutableArray array];
            subfolderEntries[subfolderPath] = bucket;
        }
        [bucket addObject:entry];
    }

    NSMutableArray<VLCLibraryVideoFoldersNode *> * const folders = [NSMutableArray array];
    [subfolderEntries enumerateKeysAndObjectsUsingBlock:^(NSString * const subfolderPath,
                                                          NSMutableArray<VLCLibraryVideoFoldersEntry *> * const inside,
                                                          BOOL * const __unused stop) {
        BOOL hasMatchingVideo = filter == VLCLibraryVideoFoldersFilterAll;
        for (VLCLibraryVideoFoldersEntry * const entry in inside) {
            if (hasMatchingVideo) {
                break;
            }
            hasMatchingVideo = [entry matchesFilter:filter];
        }
        if (hasMatchingVideo) {
            [folders addObject:[self folderNodeWithPath:subfolderPath libraryFolder:nil entries:inside]];
        }
    }];

    NSMutableArray<VLCLibraryVideoFoldersNode *> * const nodes =
        [[folders sortedArrayUsingComparator:folderComparator] mutableCopy];
    for (VLCLibraryVideoFoldersEntry * const entry in [videos sortedArrayUsingDescriptors:videoSortDescriptors]) {
        [nodes addObject:[self videoNodeWithEntry:entry]];
    }
    return nodes.copy;
}

@end
