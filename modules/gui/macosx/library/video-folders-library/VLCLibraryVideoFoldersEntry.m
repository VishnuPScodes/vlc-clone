/*****************************************************************************
 * VLCLibraryVideoFoldersEntry.m: MacOS X interface module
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

#import "VLCLibraryVideoFoldersEntry.h"

#import "extensions/NSString+Helpers.h"
#import "library/VLCInputItem.h"
#import "library/VLCLibraryDataTypes.h"

#import <vlc_media_library.h>

NSString * const VLCLibraryVideoFoldersSortKeyName = @"fileName";
NSString * const VLCLibraryVideoFoldersSortKeyDuration = @"durationMilliseconds";
NSString * const VLCLibraryVideoFoldersSortKeyLastWatched = @"lastWatchedSortValue";
NSString * const VLCLibraryVideoFoldersSortKeyProgress = @"watchedFraction";

@interface VLCLibraryVideoFoldersEntry ()
@property (readonly) double lastWatchedSortValue;
@end

@implementation VLCLibraryVideoFoldersEntry

+ (NSDateFormatter *)lastWatchedDateFormatter
{
    static NSDateFormatter *formatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateStyle = NSDateFormatterMediumStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
        formatter.doesRelativeDateFormatting = YES;
    });
    return formatter;
}

- (instancetype)initWithMediaItem:(VLCMediaLibraryMediaItem *)mediaItem
{
    NSParameterAssert(mediaItem);
    self = [super init];
    if (self) {
        _mediaItem = mediaItem;
        _libraryID = mediaItem.libraryID;

        VLCMediaLibraryFile *mainFile = nil;
        for (VLCMediaLibraryFile * const file in mediaItem.files) {
            if (file.fileType == VLC_ML_FILE_TYPE_MAIN) {
                mainFile = file;
                break;
            }
        }
        if (mainFile == nil) {
            mainFile = mediaItem.files.firstObject;
        }
        NSURL *fileURL = mainFile.fileURL;
        if (fileURL == nil && mediaItem.inputItem.MRL.length > 0) {
            fileURL = [NSURL URLWithString:mediaItem.inputItem.MRL];
        }
        _fileURL = fileURL;

        NSString *fileName = fileURL.isFileURL ? fileURL.lastPathComponent : nil;
        if (fileName.length == 0) {
            fileName = mediaItem.title.length > 0 ? mediaItem.title : mediaItem.displayString;
        }
        _fileName = fileName ?: @"";
        _folderPath = fileURL.isFileURL
            ? [fileURL.path.stringByDeletingLastPathComponent stringByAbbreviatingWithTildeInPath]
            : @"";

        _durationMilliseconds = MAX(mediaItem.duration, 0);
        _durationString = _durationMilliseconds > 0
            ? [NSString stringWithTimeFromMilliseconds:_durationMilliseconds]
            : @"--:--";

        /* The media library stores the progress as a 0-1 position, and resets
         * it (to -1) once the end of the media is reached, increasing the play
         * count instead. */
        const float progress = mediaItem.progress;
        if (progress > 0.f && progress < 1.f) {
            _watchState = VLCLibraryVideoWatchStateInProgress;
            _watchedFraction = progress;
        } else if (mediaItem.playCount > 0) {
            _watchState = VLCLibraryVideoWatchStateCompleted;
            _watchedFraction = 1.;
        } else {
            _watchState = VLCLibraryVideoWatchStateNotStarted;
            _watchedFraction = 0.;
        }

        switch (_watchState) {
            case VLCLibraryVideoWatchStateInProgress: {
                const long percent = MIN(99, MAX(1, lround(_watchedFraction * 100.)));
                if (_durationMilliseconds > 0) {
                    const int64_t remaining = (int64_t)(_durationMilliseconds * (1. - _watchedFraction));
                    _progressString = [NSString stringWithFormat:_NS("%li%% · %@ left"),
                                       percent,
                                       [NSString stringWithTimeFromMilliseconds:remaining]];
                } else {
                    _progressString = [NSString stringWithFormat:@"%li%%", percent];
                }
                break;
            }
            case VLCLibraryVideoWatchStateCompleted:
                _progressString = _NS("100% · Completed");
                break;
            case VLCLibraryVideoWatchStateNotStarted:
            default:
                _progressString = _NS("Not started");
                break;
        }

        const time_t lastPlayed = mediaItem.lastPlayedDate;
        if (lastPlayed > 0) {
            _lastWatchedDate = [NSDate dateWithTimeIntervalSince1970:lastPlayed];
            _lastWatchedString = [VLCLibraryVideoFoldersEntry.lastWatchedDateFormatter
                                  stringFromDate:_lastWatchedDate];
            _lastWatchedSortValue = (double)lastPlayed;
        } else {
            _lastWatchedString = @"—";
            _lastWatchedSortValue = 0.;
        }
    }
    return self;
}

- (BOOL)matchesFilter:(VLCLibraryVideoFoldersFilter)filter
{
    switch (filter) {
        case VLCLibraryVideoFoldersFilterNotStarted:
            return self.watchState == VLCLibraryVideoWatchStateNotStarted;
        case VLCLibraryVideoFoldersFilterInProgress:
            return self.watchState == VLCLibraryVideoWatchStateInProgress;
        case VLCLibraryVideoFoldersFilterCompleted:
            return self.watchState == VLCLibraryVideoWatchStateCompleted;
        case VLCLibraryVideoFoldersFilterAll:
        default:
            return YES;
    }
}

- (BOOL)matchesSearchString:(NSString *)searchString
{
    NSString * const trimmed =
        [searchString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) {
        return YES;
    }
    const NSStringCompareOptions options = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
    if ([self.fileName rangeOfString:trimmed options:options].location != NSNotFound) {
        return YES;
    }
    NSString * const title = self.mediaItem.title;
    return title.length > 0 && [title rangeOfString:trimmed options:options].location != NSNotFound;
}

- (BOOL)fileIsReachable
{
    NSURL * const fileURL = self.fileURL;
    if (fileURL == nil) {
        return NO;
    }
    if (!fileURL.isFileURL) {
        /* not a local file (e.g. network share MRL), let the player decide */
        return YES;
    }
    return [NSFileManager.defaultManager isReadableFileAtPath:fileURL.path];
}

+ (NSArray<NSSortDescriptor *> *)sortDescriptorsForKey:(NSString *)key ascending:(BOOL)ascending
{
    NSSortDescriptor * const nameDescriptor =
        [NSSortDescriptor sortDescriptorWithKey:VLCLibraryVideoFoldersSortKeyName
                                      ascending:YES
                                       selector:@selector(localizedStandardCompare:)];
    if ([key isEqualToString:VLCLibraryVideoFoldersSortKeyName]) {
        return @[[NSSortDescriptor sortDescriptorWithKey:VLCLibraryVideoFoldersSortKeyName
                                               ascending:ascending
                                                selector:@selector(localizedStandardCompare:)]];
    }
    if ([key isEqualToString:VLCLibraryVideoFoldersSortKeyDuration] ||
        [key isEqualToString:VLCLibraryVideoFoldersSortKeyLastWatched] ||
        [key isEqualToString:VLCLibraryVideoFoldersSortKeyProgress]) {
        return @[[NSSortDescriptor sortDescriptorWithKey:key ascending:ascending], nameDescriptor];
    }
    return @[nameDescriptor];
}

@end
