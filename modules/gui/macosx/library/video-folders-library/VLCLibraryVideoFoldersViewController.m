/*****************************************************************************
 * VLCLibraryVideoFoldersViewController.m: MacOS X interface module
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

#import "VLCLibraryVideoFoldersViewController.h"

#import "extensions/NSString+Helpers.h"
#import "library/VLCInputItem.h"
#import "library/VLCLibraryController.h"
#import "library/VLCLibraryDataTypes.h"
#import "library/VLCLibraryModel.h"
#import "library/VLCLibrarySegment.h"
#import "library/VLCLibraryWindow.h"
#import "library/video-folders-library/VLCLibraryVideoFoldersEntry.h"
#import "library/video-folders-library/VLCLibraryVideoFoldersTableCellViews.h"
#import "main/VLCMain.h"
#import "playqueue/VLCPlayQueueController.h"
#import "playqueue/VLCPlayerController.h"
#import "views/VLCUIUnits.h"

#import <vlc_media_library.h>

static NSString * const VLCVideoFoldersSortKeyDefaultsKey = @"VLCLibraryVideoFoldersSortKey";
static NSString * const VLCVideoFoldersSortAscendingDefaultsKey = @"VLCLibraryVideoFoldersSortAscending";
static NSString * const VLCVideoFoldersFilterDefaultsKey = @"VLCLibraryVideoFoldersFilter";

static NSString * const VLCVideoFoldersThumbnailColumn = @"thumbnail";
static NSString * const VLCVideoFoldersNameColumn = @"name";
static NSString * const VLCVideoFoldersDurationColumn = @"duration";
static NSString * const VLCVideoFoldersProgressColumn = @"progress";
static NSString * const VLCVideoFoldersLastWatchedColumn = @"lastWatched";

static const CGFloat VLCVideoFoldersRowHeight = 60.;
static const NSTimeInterval VLCVideoFoldersReloadDelay = .4;

// MARK: - Table view handling the return key

@interface VLCLibraryVideoFoldersTableView : NSTableView
@end

@implementation VLCLibraryVideoFoldersTableView

- (void)keyDown:(NSEvent *)event
{
    const unsigned short keyCode = event.keyCode;
    /* return and keypad enter */
    if ((keyCode == 36 || keyCode == 76) && self.selectedRow >= 0 && self.doubleAction != NULL) {
        [NSApp sendAction:self.doubleAction to:self.target from:self];
        return;
    }
    [super keyDown:event];
}

@end

// MARK: - View controller

@interface VLCLibraryVideoFoldersViewController () <NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate>
{
    NSView *_containerView;
    NSButton *_addFolderButton;
    NSPopUpButton *_foldersButton;
    NSButton *_refreshButton;
    NSSegmentedControl *_filterControl;
    NSSearchField *_searchField;
    NSTextField *_statusLabel;
    NSProgressIndicator *_scanIndicator;
    VLCLibraryVideoFoldersTableView *_tableView;
    NSScrollView *_tableScrollView;
    NSStackView *_emptyStateView;
    NSTextField *_emptyStateLabel;
    NSButton *_emptyStateAddFolderButton;
    NSMenu *_contextMenu;

    NSArray<VLCLibraryVideoFoldersEntry *> *_allEntries;
    NSArray<VLCLibraryVideoFoldersEntry *> *_displayedEntries;
    NSArray<VLCMediaLibraryEntryPoint *> *_folders;
    NSString *_sortKey;
    BOOL _sortAscending;
    VLCLibraryVideoFoldersFilter _filter;
    NSUInteger _fetchGeneration;
    BOOL _reloadScheduled;
    BOOL _scanning;
    BOOL _initialFetchDone;
}
@end

@implementation VLCLibraryVideoFoldersViewController

- (instancetype)initWithLibraryWindow:(VLCLibraryWindow *)libraryWindow
{
    self = [super initWithLibraryWindow:libraryWindow];
    if (self) {
        _allEntries = @[];
        _displayedEntries = @[];
        _folders = @[];

        NSUserDefaults * const defaults = NSUserDefaults.standardUserDefaults;
        NSString * const storedSortKey = [defaults stringForKey:VLCVideoFoldersSortKeyDefaultsKey];
        NSArray<NSString *> * const validSortKeys = @[VLCLibraryVideoFoldersSortKeyName,
                                                     VLCLibraryVideoFoldersSortKeyDuration,
                                                     VLCLibraryVideoFoldersSortKeyLastWatched,
                                                     VLCLibraryVideoFoldersSortKeyProgress];
        _sortKey = [validSortKeys containsObject:storedSortKey] ? storedSortKey : VLCLibraryVideoFoldersSortKeyName;
        _sortAscending = [defaults objectForKey:VLCVideoFoldersSortAscendingDefaultsKey] != nil
            ? [defaults boolForKey:VLCVideoFoldersSortAscendingDefaultsKey]
            : YES;
        const NSInteger storedFilter = [defaults integerForKey:VLCVideoFoldersFilterDefaultsKey];
        _filter = (storedFilter >= VLCLibraryVideoFoldersFilterAll &&
                   storedFilter <= VLCLibraryVideoFoldersFilterCompleted)
            ? (VLCLibraryVideoFoldersFilter)storedFilter
            : VLCLibraryVideoFoldersFilterAll;

        [self setupViews];
        [self connect];
    }
    return self;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

// MARK: - View setup

- (void)setupViews
{
    _containerView = [[NSView alloc] init];
    _containerView.translatesAutoresizingMaskIntoConstraints = NO;

    // Header: folder management, filter and search
    _addFolderButton = [NSButton buttonWithTitle:_NS("Add Folder…")
                                          target:self
                                          action:@selector(addFolder:)];
    _addFolderButton.toolTip = _NS("Add a folder from your Mac to the Video Library");
    if (@available(macOS 11.0, *)) {
        _addFolderButton.image = [NSImage imageWithSystemSymbolName:@"folder.badge.plus"
                                           accessibilityDescription:nil];
        _addFolderButton.imagePosition = NSImageLeading;
    }

    _foldersButton = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    _foldersButton.toolTip = _NS("Folders in the Video Library");
    _foldersButton.menu.delegate = self;
    [self rebuildFoldersMenu];

    _refreshButton = [NSButton buttonWithTitle:_NS("Refresh")
                                        target:self
                                        action:@selector(refreshAllFolders:)];
    _refreshButton.toolTip = _NS("Scan all folders again for added or removed videos");
    if (@available(macOS 11.0, *)) {
        _refreshButton.image = [NSImage imageWithSystemSymbolName:@"arrow.clockwise"
                                           accessibilityDescription:nil];
        _refreshButton.imagePosition = NSImageLeading;
    }

    _filterControl = [NSSegmentedControl segmentedControlWithLabels:@[_NS("All"),
                                                                      _NS("Not Started"),
                                                                      _NS("In Progress"),
                                                                      _NS("Completed")]
                                                       trackingMode:NSSegmentSwitchTrackingSelectOne
                                                             target:self
                                                             action:@selector(filterChanged:)];
    _filterControl.selectedSegment = _filter;

    _searchField = [[NSSearchField alloc] init];
    _searchField.placeholderString = _NS("Search by file name");
    _searchField.target = self;
    _searchField.action = @selector(searchChanged:);
    [_searchField.widthAnchor constraintGreaterThanOrEqualToConstant:160.].active = YES;
    [_searchField.widthAnchor constraintLessThanOrEqualToConstant:260.].active = YES;

    NSView * const spacer = [[NSView alloc] init];
    [spacer setContentHuggingPriority:NSLayoutPriorityDefaultLow - 1
                       forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSStackView * const headerStack = [NSStackView stackViewWithViews:@[_addFolderButton,
                                                                        _foldersButton,
                                                                        _refreshButton,
                                                                        spacer,
                                                                        _filterControl,
                                                                        _searchField]];
    headerStack.translatesAutoresizingMaskIntoConstraints = NO;
    headerStack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    headerStack.spacing = 8.;
    headerStack.alignment = NSLayoutAttributeCenterY;
    [headerStack setVisibilityPriority:NSStackViewVisibilityPriorityDetachOnlyIfNecessary
                               forView:_refreshButton];

    // Status line
    _statusLabel = [NSTextField labelWithString:@""];
    _statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _statusLabel.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    _statusLabel.textColor = NSColor.secondaryLabelColor;
    _statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    _scanIndicator = [[NSProgressIndicator alloc] init];
    _scanIndicator.translatesAutoresizingMaskIntoConstraints = NO;
    _scanIndicator.style = NSProgressIndicatorStyleSpinning;
    _scanIndicator.controlSize = NSControlSizeSmall;
    _scanIndicator.displayedWhenStopped = NO;

    // Table
    _tableView = [[VLCLibraryVideoFoldersTableView alloc] init];
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.target = self;
    _tableView.doubleAction = @selector(playClickedOrSelectedEntry:);
    _tableView.rowHeight = VLCVideoFoldersRowHeight;
    _tableView.allowsMultipleSelection = NO;
    _tableView.allowsEmptySelection = YES;
    _tableView.allowsColumnReordering = NO;
    _tableView.usesAlternatingRowBackgroundColors = YES;
    _tableView.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    _tableView.intercellSpacing = NSMakeSize(4., 0.);
    if (@available(macOS 11.0, *)) {
        _tableView.style = NSTableViewStyleFullWidth;
    }

    [self addColumnWithIdentifier:VLCVideoFoldersThumbnailColumn
                            title:@""
                            width:100.
                         minWidth:100.
                         maxWidth:100.
                          sortKey:nil];
    [self addColumnWithIdentifier:VLCVideoFoldersNameColumn
                            title:_NS("Video")
                            width:360.
                         minWidth:180.
                         maxWidth:CGFLOAT_MAX
                          sortKey:VLCLibraryVideoFoldersSortKeyName];
    [self addColumnWithIdentifier:VLCVideoFoldersDurationColumn
                            title:_NS("Duration")
                            width:80.
                         minWidth:70.
                         maxWidth:120.
                          sortKey:VLCLibraryVideoFoldersSortKeyDuration];
    [self addColumnWithIdentifier:VLCVideoFoldersProgressColumn
                            title:_NS("Watching Progress")
                            width:190.
                         minWidth:150.
                         maxWidth:320.
                          sortKey:VLCLibraryVideoFoldersSortKeyProgress];
    [self addColumnWithIdentifier:VLCVideoFoldersLastWatchedColumn
                            title:_NS("Last Watched")
                            width:150.
                         minWidth:110.
                         maxWidth:240.
                          sortKey:VLCLibraryVideoFoldersSortKeyLastWatched];
    _tableView.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:_sortKey ascending:_sortAscending]];

    _contextMenu = [[NSMenu alloc] init];
    _contextMenu.delegate = self;
    _tableView.menu = _contextMenu;

    _tableScrollView = [[NSScrollView alloc] init];
    _tableScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _tableScrollView.documentView = _tableView;
    _tableScrollView.hasVerticalScroller = YES;
    _tableScrollView.hasHorizontalScroller = NO;
    _tableScrollView.autohidesScrollers = YES;
    _tableScrollView.borderType = NSNoBorder;
    /* Leave room for the floating controls bar at the bottom of the window */
    _tableScrollView.automaticallyAdjustsContentInsets = NO;
    _tableScrollView.contentInsets =
        NSEdgeInsetsMake(0., 0., VLCUIUnits.libraryWindowControlsBarHeight + VLCUIUnits.largeSpacing * 2, 0.);

    // Empty state, shown above the table when there is nothing to list
    _emptyStateLabel = [NSTextField wrappingLabelWithString:@""];
    _emptyStateLabel.alignment = NSTextAlignmentCenter;
    _emptyStateLabel.textColor = NSColor.secondaryLabelColor;
    _emptyStateLabel.font = [NSFont systemFontOfSize:NSFont.systemFontSize + 2.];
    [_emptyStateLabel.widthAnchor constraintLessThanOrEqualToConstant:420.].active = YES;
    _emptyStateAddFolderButton = [NSButton buttonWithTitle:_NS("Add Folder…")
                                                    target:self
                                                    action:@selector(addFolder:)];
    _emptyStateView = [NSStackView stackViewWithViews:@[_emptyStateLabel, _emptyStateAddFolderButton]];
    _emptyStateView.translatesAutoresizingMaskIntoConstraints = NO;
    _emptyStateView.orientation = NSUserInterfaceLayoutOrientationVertical;
    _emptyStateView.spacing = 12.;
    _emptyStateView.hidden = YES;

    [_containerView addSubview:headerStack];
    [_containerView addSubview:_statusLabel];
    [_containerView addSubview:_scanIndicator];
    [_containerView addSubview:_tableScrollView];
    [_containerView addSubview:_emptyStateView];

    [NSLayoutConstraint activateConstraints:@[
        [headerStack.topAnchor constraintEqualToAnchor:_containerView.topAnchor
                                              constant:VLCUIUnits.libraryWindowContentSafeTopInset + VLCUIUnits.mediumSpacing],
        [headerStack.leadingAnchor constraintEqualToAnchor:_containerView.leadingAnchor constant:16.],
        [headerStack.trailingAnchor constraintEqualToAnchor:_containerView.trailingAnchor constant:-16.],

        [_statusLabel.topAnchor constraintEqualToAnchor:headerStack.bottomAnchor constant:8.],
        [_statusLabel.leadingAnchor constraintEqualToAnchor:headerStack.leadingAnchor],
        [_scanIndicator.leadingAnchor constraintEqualToAnchor:_statusLabel.trailingAnchor constant:6.],
        [_scanIndicator.centerYAnchor constraintEqualToAnchor:_statusLabel.centerYAnchor],
        [_scanIndicator.trailingAnchor constraintLessThanOrEqualToAnchor:headerStack.trailingAnchor],

        [_tableScrollView.topAnchor constraintEqualToAnchor:_statusLabel.bottomAnchor constant:6.],
        [_tableScrollView.leadingAnchor constraintEqualToAnchor:_containerView.leadingAnchor],
        [_tableScrollView.trailingAnchor constraintEqualToAnchor:_containerView.trailingAnchor],
        [_tableScrollView.bottomAnchor constraintEqualToAnchor:_containerView.bottomAnchor],

        [_emptyStateView.centerXAnchor constraintEqualToAnchor:_tableScrollView.centerXAnchor],
        [_emptyStateView.centerYAnchor constraintEqualToAnchor:_tableScrollView.centerYAnchor],
        [_emptyStateView.leadingAnchor constraintGreaterThanOrEqualToAnchor:_containerView.leadingAnchor constant:24.],
    ]];
}

- (void)addColumnWithIdentifier:(NSString *)identifier
                          title:(NSString *)title
                          width:(CGFloat)width
                       minWidth:(CGFloat)minWidth
                       maxWidth:(CGFloat)maxWidth
                        sortKey:(nullable NSString *)sortKey
{
    NSTableColumn * const column = [[NSTableColumn alloc] initWithIdentifier:identifier];
    column.title = title;
    column.width = width;
    column.minWidth = minWidth;
    column.maxWidth = maxWidth;
    column.editable = NO;
    if (sortKey != nil) {
        /* Name sorts ascending first, the others (longest, most recent,
         * most watched) descending first */
        const BOOL ascendingFirst = [sortKey isEqualToString:VLCLibraryVideoFoldersSortKeyName];
        column.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:sortKey
                                                                       ascending:ascendingFirst];
        column.headerToolTip = [NSString stringWithFormat:_NS("Sort by %@"), title.lowercaseString];
    } else {
        column.resizingMask = NSTableColumnNoResizing;
    }
    [_tableView addTableColumn:column];
}

// MARK: - Segment presentation & connection

- (NSArray<NSLayoutConstraint *> *)placeholderImageViewSizeConstraints
{
    return @[];
}

- (void)presentVideoFoldersView
{
    [self.libraryWindow displayLibraryView:_containerView];
    [self reloadFolders];
    [self reloadEntries];
}

- (void)connect
{
    if (self.connected) {
        return;
    }
    [super connect];

    NSNotificationCenter * const center = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name in @[VLCLibraryModelVideoMediaListReset,
                                      VLCLibraryModelVideoMediaItemUpdated,
                                      VLCLibraryModelVideoMediaItemDeleted,
                                      VLCLibraryModelMediaItemUpdated,
                                      VLCLibraryModelMediaItemDeleted,
                                      VLCLibraryModelMediaItemThumbnailGenerated,
                                      VLCLibraryModelAllCachesDropped]) {
        [center addObserver:self selector:@selector(libraryContentChanged:) name:name object:nil];
    }
    [center addObserver:self
               selector:@selector(foldersChanged:)
                   name:VLCLibraryModelListOfMonitoredFoldersUpdated
                 object:nil];
    [center addObserver:self
               selector:@selector(discoveryStarted:)
                   name:VLCLibraryModelDiscoveryStarted
                 object:nil];
    for (NSNotificationName name in @[VLCLibraryModelDiscoveryCompleted, VLCLibraryModelDiscoveryFailed]) {
        [center addObserver:self selector:@selector(discoveryFinished:) name:name object:nil];
    }

    [self reloadFolders];
    [self reloadEntries];
}

- (void)disconnect
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [super disconnect];
}

// MARK: - Notifications

- (void)libraryContentChanged:(NSNotification *)notification
{
    [self scheduleReload];
}

- (void)foldersChanged:(NSNotification *)notification
{
    [self reloadFolders];
    [self scheduleReload];
}

- (void)discoveryStarted:(NSNotification *)notification
{
    _scanning = YES;
    [self updateStatus];
}

- (void)discoveryFinished:(NSNotification *)notification
{
    _scanning = NO;
    [self reloadFolders];
    [self scheduleReload];
}

- (void)scheduleReload
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_reloadScheduled || !self.connected) {
            return;
        }
        self->_reloadScheduled = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(VLCVideoFoldersReloadDelay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            self->_reloadScheduled = NO;
            [self reloadEntries];
        });
    });
}

// MARK: - Data

- (void)reloadFolders
{
    NSArray<VLCMediaLibraryEntryPoint *> * const folders =
        VLCMain.sharedInstance.libraryController.libraryModel.listOfMonitoredFolders ?: @[];
    NSMutableArray<VLCMediaLibraryEntryPoint *> * const visibleFolders =
        [NSMutableArray arrayWithCapacity:folders.count];
    for (VLCMediaLibraryEntryPoint * const folder in folders) {
        if (!folder.isBanned) {
            [visibleFolders addObject:folder];
        }
    }
    _folders = [visibleFolders sortedArrayUsingComparator:^NSComparisonResult(VLCMediaLibraryEntryPoint * const a,
                                                                              VLCMediaLibraryEntryPoint * const b) {
        return [a.decodedMRL localizedStandardCompare:b.decodedMRL];
    }];
    [self rebuildFoldersMenu];
    [self updateStatus];
}

- (void)reloadEntries
{
    const NSUInteger generation = ++_fetchGeneration;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<VLCLibraryVideoFoldersEntry *> * const entries = [NSMutableArray array];
        vlc_medialibrary_t * const p_ml = vlc_ml_instance_get(getIntf());
        if (p_ml != NULL) {
            const vlc_ml_query_params_t queryParams = {
                .psz_pattern = NULL,
                .i_sort = VLC_ML_SORTING_DEFAULT,
                .b_desc = false,
            };
            vlc_ml_media_list_t * const p_list = vlc_ml_list_video_media(p_ml, &queryParams);
            if (p_list != NULL) {
                /* The media library already identifies media by their file,
                 * but guard against duplicates if overlapping folders were
                 * added. */
                NSMutableSet<NSNumber *> * const seenIDs = [NSMutableSet setWithCapacity:p_list->i_nb_items];
                NSMutableSet<NSString *> * const seenPaths = [NSMutableSet setWithCapacity:p_list->i_nb_items];
                for (size_t i = 0; i < p_list->i_nb_items; i++) {
                    VLCMediaLibraryMediaItem * const mediaItem =
                        [[VLCMediaLibraryMediaItem alloc] initWithMediaItem:&p_list->p_items[i]];
                    if (mediaItem == nil) {
                        continue;
                    }
                    VLCLibraryVideoFoldersEntry * const entry =
                        [[VLCLibraryVideoFoldersEntry alloc] initWithMediaItem:mediaItem];
                    NSString * const path = entry.fileURL.standardizedURL.absoluteString;
                    if ([seenIDs containsObject:@(entry.libraryID)] ||
                        (path != nil && [seenPaths containsObject:path])) {
                        continue;
                    }
                    [seenIDs addObject:@(entry.libraryID)];
                    if (path != nil) {
                        [seenPaths addObject:path];
                    }
                    [entries addObject:entry];
                }
                vlc_ml_media_list_release(p_list);
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self->_fetchGeneration) {
                return;
            }
            self->_allEntries = entries.copy;
            self->_initialFetchDone = YES;
            [self applyFilterAndSort];
        });
    });
}

- (void)applyFilterAndSort
{
    VLCLibraryVideoFoldersEntry * const selectedEntry = self.selectedEntry;
    const int64_t selectedID = selectedEntry != nil ? selectedEntry.libraryID : -1;

    NSString * const searchString = _searchField.stringValue;
    const VLCLibraryVideoFoldersFilter filter = _filter;
    NSPredicate * const predicate =
        [NSPredicate predicateWithBlock:^BOOL(VLCLibraryVideoFoldersEntry * const entry, NSDictionary * const __unused bindings) {
        return [entry matchesFilter:filter] && [entry matchesSearchString:searchString];
    }];
    NSArray<VLCLibraryVideoFoldersEntry *> * const filtered = [_allEntries filteredArrayUsingPredicate:predicate];
    _displayedEntries =
        [filtered sortedArrayUsingDescriptors:[VLCLibraryVideoFoldersEntry sortDescriptorsForKey:_sortKey
                                                                                       ascending:_sortAscending]];
    [_tableView reloadData];

    if (selectedID >= 0) {
        const NSUInteger newIndex =
            [_displayedEntries indexOfObjectPassingTest:^BOOL(VLCLibraryVideoFoldersEntry * const entry,
                                                              const NSUInteger __unused idx,
                                                              BOOL * const __unused stop) {
            return entry.libraryID == selectedID;
        }];
        if (newIndex != NSNotFound) {
            [_tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:newIndex] byExtendingSelection:NO];
        }
    }

    [self updateStatus];
    [self updateEmptyState];
}

- (nullable VLCLibraryVideoFoldersEntry *)entryAtRow:(NSInteger)row
{
    if (row < 0 || (NSUInteger)row >= _displayedEntries.count) {
        return nil;
    }
    return _displayedEntries[(NSUInteger)row];
}

- (nullable VLCLibraryVideoFoldersEntry *)selectedEntry
{
    return [self entryAtRow:_tableView.selectedRow];
}

- (nullable VLCLibraryVideoFoldersEntry *)clickedOrSelectedEntry
{
    const NSInteger clickedRow = _tableView.clickedRow;
    if (clickedRow >= 0) {
        return [self entryAtRow:clickedRow];
    }
    return self.selectedEntry;
}

// MARK: - Status & empty state

- (void)updateStatus
{
    NSUInteger unavailableFolders = 0;
    for (VLCMediaLibraryEntryPoint * const folder in _folders) {
        if (!folder.isPresent) {
            unavailableFolders++;
        }
    }

    NSMutableArray<NSString *> * const components = [NSMutableArray array];
    if (_displayedEntries.count != _allEntries.count) {
        [components addObject:[NSString stringWithFormat:_NS("%lu of %lu videos"),
                               (unsigned long)_displayedEntries.count,
                               (unsigned long)_allEntries.count]];
    } else {
        [components addObject:_allEntries.count == 1
            ? _NS("1 video")
            : [NSString stringWithFormat:_NS("%lu videos"), (unsigned long)_allEntries.count]];
    }
    [components addObject:_folders.count == 1
        ? _NS("1 folder")
        : [NSString stringWithFormat:_NS("%lu folders"), (unsigned long)_folders.count]];
    if (unavailableFolders > 0) {
        [components addObject:[NSString stringWithFormat:_NS("%lu unavailable"), (unsigned long)unavailableFolders]];
    }
    if (_scanning) {
        [components addObject:_NS("Scanning folders…")];
    }
    _statusLabel.stringValue = [components componentsJoinedByString:@" · "];

    if (_scanning) {
        [_scanIndicator startAnimation:self];
    } else {
        [_scanIndicator stopAnimation:self];
    }
}

- (void)updateEmptyState
{
    if (_displayedEntries.count > 0 || !_initialFetchDone) {
        _emptyStateView.hidden = YES;
        return;
    }

    _emptyStateAddFolderButton.hidden = YES;
    if (_folders.count == 0) {
        _emptyStateLabel.stringValue =
            _NS("Your Video Library is empty.\nAdd a folder from your Mac and all the videos inside it will appear here.");
        _emptyStateAddFolderButton.hidden = NO;
    } else if (_allEntries.count == 0) {
        _emptyStateLabel.stringValue = _scanning
            ? _NS("Scanning your folders for videos…")
            : _NS("No videos were found in your folders yet.\nUse Refresh after adding new videos.");
    } else {
        _emptyStateLabel.stringValue = _NS("No videos match the current filter or search.");
    }
    _emptyStateView.hidden = NO;
}

// MARK: - Actions

- (IBAction)filterChanged:(id)sender
{
    const NSInteger selected = _filterControl.selectedSegment;
    _filter = (selected >= VLCLibraryVideoFoldersFilterAll && selected <= VLCLibraryVideoFoldersFilterCompleted)
        ? (VLCLibraryVideoFoldersFilter)selected
        : VLCLibraryVideoFoldersFilterAll;
    [NSUserDefaults.standardUserDefaults setInteger:_filter forKey:VLCVideoFoldersFilterDefaultsKey];
    [self applyFilterAndSort];
}

- (IBAction)searchChanged:(id)sender
{
    [self applyFilterAndSort];
}

- (IBAction)addFolder:(id)sender
{
    NSOpenPanel * const openPanel = [NSOpenPanel openPanel];
    openPanel.title = _NS("Add Folders to the Video Library");
    openPanel.prompt = _NS("Add");
    openPanel.message = _NS("All videos inside the selected folders and their subfolders will be added. No files are moved or modified.");
    openPanel.canChooseFiles = NO;
    openPanel.canChooseDirectories = YES;
    openPanel.allowsMultipleSelection = YES;
    openPanel.canCreateDirectories = NO;

    NSWindow * const window = self.libraryWindow;
    [openPanel beginSheetModalForWindow:window completionHandler:^(const NSModalResponse response) {
        if (response != NSModalResponseOK) {
            return;
        }
        VLCLibraryController * const libraryController = VLCMain.sharedInstance.libraryController;
        for (NSURL * const url in openPanel.URLs) {
            if ([self isURLAlreadyCovered:url]) {
                continue;
            }
            const int result = [libraryController addFolderWithFileURL:url];
            if (result != VLC_SUCCESS) {
                msg_Warn(getIntf(), "Video Library: could not add folder %s (%i)",
                         url.path.UTF8String, result);
            }
        }
        self->_scanning = YES;
        [self updateStatus];
        [self updateEmptyState];
    }];
}

/// Whether the folder is already part of the library (itself or via a parent folder)
- (BOOL)isURLAlreadyCovered:(NSURL *)url
{
    NSString * const path = url.URLByStandardizingPath.path;
    for (VLCMediaLibraryEntryPoint * const folder in _folders) {
        NSURL * const folderURL = [NSURL URLWithString:folder.MRL];
        NSString * const folderPath = folderURL.URLByStandardizingPath.path;
        if (folderPath.length == 0) {
            continue;
        }
        if ([path isEqualToString:folderPath] ||
            [path hasPrefix:[folderPath stringByAppendingString:@"/"]]) {
            return YES;
        }
    }
    return NO;
}

- (IBAction)refreshAllFolders:(id)sender
{
    VLCLibraryController * const libraryController = VLCMain.sharedInstance.libraryController;
    for (VLCMediaLibraryEntryPoint * const folder in _folders) {
        NSURL * const folderURL = [NSURL URLWithString:folder.MRL];
        if (folderURL != nil) {
            [libraryController reloadFolderWithFileURL:folderURL];
        }
    }
    [self reloadFolders];
    [self scheduleReload];
}

- (IBAction)refreshFolder:(NSMenuItem *)sender
{
    VLCMediaLibraryEntryPoint * const folder = sender.representedObject;
    NSURL * const folderURL = [NSURL URLWithString:folder.MRL];
    if (folderURL != nil) {
        [VLCMain.sharedInstance.libraryController reloadFolderWithFileURL:folderURL];
    }
}

- (IBAction)showFolderInFinder:(NSMenuItem *)sender
{
    VLCMediaLibraryEntryPoint * const folder = sender.representedObject;
    NSURL * const folderURL = [NSURL URLWithString:folder.MRL];
    if (folderURL.isFileURL && [NSFileManager.defaultManager fileExistsAtPath:folderURL.path]) {
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[folderURL]];
    } else {
        NSBeep();
    }
}

- (IBAction)removeFolder:(NSMenuItem *)sender
{
    VLCMediaLibraryEntryPoint * const folder = sender.representedObject;
    NSURL * const folderURL = [NSURL URLWithString:folder.MRL];
    if (folderURL == nil) {
        return;
    }

    NSAlert * const alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = [NSString stringWithFormat:_NS("Remove “%@” from the Video Library?"),
                         folder.decodedMRL.lastPathComponent];
    alert.informativeText = _NS("The folder and its video files stay untouched on your Mac. "
                                "Its videos will no longer be listed, and their saved watching progress will be forgotten.");
    [alert addButtonWithTitle:_NS("Remove")];
    [alert addButtonWithTitle:_NS("Cancel")];
    [alert beginSheetModalForWindow:self.libraryWindow completionHandler:^(const NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn) {
            return;
        }
        [VLCMain.sharedInstance.libraryController removeFolderWithFileURL:folderURL];
        [self reloadFolders];
        [self scheduleReload];
    }];
}

- (IBAction)playClickedOrSelectedEntry:(id)sender
{
    VLCLibraryVideoFoldersEntry * const entry = self.clickedOrSelectedEntry;
    if (entry != nil) {
        [self playEntry:entry fromBeginning:NO];
    }
}

- (IBAction)playFromBeginning:(id)sender
{
    VLCLibraryVideoFoldersEntry * const entry = self.clickedOrSelectedEntry;
    if (entry != nil) {
        [self playEntry:entry fromBeginning:YES];
    }
}

- (void)playEntry:(VLCLibraryVideoFoldersEntry *)entry fromBeginning:(BOOL)fromBeginning
{
    if (!entry.fileIsReachable) {
        NSAlert * const alert = [[NSAlert alloc] init];
        alert.alertStyle = NSAlertStyleWarning;
        alert.messageText = [NSString stringWithFormat:_NS("“%@” cannot be opened"), entry.fileName];
        alert.informativeText = _NS("The file could not be found or is not readable. It may have been moved, renamed or deleted, "
                                    "or it is on a disk that is not connected. Refresh the library to update the list.");
        [alert addButtonWithTitle:_NS("Refresh Library")];
        [alert addButtonWithTitle:_NS("Cancel")];
        [alert beginSheetModalForWindow:self.libraryWindow completionHandler:^(const NSModalResponse response) {
            if (response == NSAlertFirstButtonReturn) {
                [self refreshAllFolders:nil];
            }
        }];
        return;
    }

    VLCPlayerController * const playerController =
        VLCMain.sharedInstance.playQueueController.playerController;
    NSString * const mrl = entry.mediaItem.inputItem.MRL;
    playerController.mediaMRLToPlayFromBeginning = fromBeginning ? mrl : nil;
    playerController.mediaMRLToResumeWithoutAsking = fromBeginning ? nil : mrl;
    [VLCMain.sharedInstance.libraryController appendItemToPlayQueue:entry.mediaItem playImmediately:YES];
}

- (IBAction)markAsUnwatched:(id)sender
{
    VLCLibraryVideoFoldersEntry * const entry = self.clickedOrSelectedEntry;
    if (entry != nil) {
        [entry.mediaItem markAsUnplayed];
        [self scheduleReload];
    }
}

- (IBAction)showEntryInFinder:(id)sender
{
    VLCLibraryVideoFoldersEntry * const entry = self.clickedOrSelectedEntry;
    if (entry.fileURL.isFileURL && entry.fileIsReachable) {
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[entry.fileURL]];
    } else {
        NSBeep();
    }
}

// MARK: - Menus

- (void)rebuildFoldersMenu
{
    NSMenu * const menu = _foldersButton.menu;
    [menu removeAllItems];

    // First item of a pull-down button is its title
    NSString * const title = _folders.count > 0
        ? [NSString stringWithFormat:_NS("Folders (%lu)"), (unsigned long)_folders.count]
        : _NS("Folders");
    [menu addItemWithTitle:title action:NULL keyEquivalent:@""];

    if (_folders.count == 0) {
        NSMenuItem * const emptyItem = [[NSMenuItem alloc] initWithTitle:_NS("No folders added yet")
                                                                  action:NULL
                                                           keyEquivalent:@""];
        emptyItem.enabled = NO;
        [menu addItem:emptyItem];
    }

    for (VLCMediaLibraryEntryPoint * const folder in _folders) {
        NSString *folderTitle = folder.decodedMRL.lastPathComponent ?: folder.decodedMRL;
        if (!folder.isPresent) {
            folderTitle = [NSString stringWithFormat:_NS("%@ (unavailable)"), folderTitle];
        }
        NSMenuItem * const folderItem = [[NSMenuItem alloc] initWithTitle:folderTitle
                                                                   action:NULL
                                                            keyEquivalent:@""];
        folderItem.toolTip = folder.decodedMRL;
        if (@available(macOS 11.0, *)) {
            folderItem.image = [NSImage imageWithSystemSymbolName:folder.isPresent ? @"folder" : @"exclamationmark.triangle"
                                         accessibilityDescription:nil];
        }

        NSMenu * const submenu = [[NSMenu alloc] initWithTitle:folderTitle];
        NSMenuItem * const pathItem = [[NSMenuItem alloc] initWithTitle:folder.decodedMRL
                                                                 action:NULL
                                                          keyEquivalent:@""];
        pathItem.enabled = NO;
        [submenu addItem:pathItem];
        [submenu addItem:NSMenuItem.separatorItem];
        for (NSArray * const spec in @[@[_NS("Refresh"), NSStringFromSelector(@selector(refreshFolder:))],
                                       @[_NS("Show in Finder"), NSStringFromSelector(@selector(showFolderInFinder:))],
                                       @[_NS("Remove from Library…"), NSStringFromSelector(@selector(removeFolder:))]]) {
            NSMenuItem * const item = [[NSMenuItem alloc] initWithTitle:spec[0]
                                                                 action:NSSelectorFromString(spec[1])
                                                          keyEquivalent:@""];
            item.target = self;
            item.representedObject = folder;
            [submenu addItem:item];
        }
        folderItem.submenu = submenu;
        [menu addItem:folderItem];
    }

    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem * const addItem = [[NSMenuItem alloc] initWithTitle:_NS("Add Folder…")
                                                            action:@selector(addFolder:)
                                                     keyEquivalent:@""];
    addItem.target = self;
    [menu addItem:addItem];
    NSMenuItem * const refreshItem = [[NSMenuItem alloc] initWithTitle:_NS("Refresh All Folders")
                                                                action:@selector(refreshAllFolders:)
                                                         keyEquivalent:@""];
    refreshItem.target = self;
    [menu addItem:refreshItem];
}

- (void)rebuildContextMenu
{
    [_contextMenu removeAllItems];
    VLCLibraryVideoFoldersEntry * const entry = self.clickedOrSelectedEntry;
    if (entry == nil) {
        return;
    }

    NSString * const playTitle = entry.watchState == VLCLibraryVideoWatchStateInProgress
        ? _NS("Resume")
        : _NS("Play");
    NSMenuItem * const playItem = [[NSMenuItem alloc] initWithTitle:playTitle
                                                             action:@selector(playClickedOrSelectedEntry:)
                                                      keyEquivalent:@""];
    playItem.target = self;
    [_contextMenu addItem:playItem];

    if (entry.watchState == VLCLibraryVideoWatchStateInProgress) {
        NSMenuItem * const restartItem = [[NSMenuItem alloc] initWithTitle:_NS("Play from Beginning")
                                                                    action:@selector(playFromBeginning:)
                                                             keyEquivalent:@""];
        restartItem.target = self;
        [_contextMenu addItem:restartItem];
    }

    if (entry.watchState != VLCLibraryVideoWatchStateNotStarted) {
        NSMenuItem * const unwatchedItem = [[NSMenuItem alloc] initWithTitle:_NS("Mark as Not Started")
                                                                      action:@selector(markAsUnwatched:)
                                                               keyEquivalent:@""];
        unwatchedItem.target = self;
        [_contextMenu addItem:unwatchedItem];
    }

    [_contextMenu addItem:NSMenuItem.separatorItem];
    NSMenuItem * const finderItem = [[NSMenuItem alloc] initWithTitle:_NS("Show in Finder")
                                                               action:@selector(showEntryInFinder:)
                                                        keyEquivalent:@""];
    finderItem.target = self;
    [_contextMenu addItem:finderItem];
}

- (void)menuNeedsUpdate:(NSMenu *)menu
{
    if (menu == _contextMenu) {
        [self rebuildContextMenu];
    } else if (menu == _foldersButton.menu) {
        [self rebuildFoldersMenu];
    }
}

// MARK: - NSTableViewDataSource

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView
{
    return (NSInteger)_displayedEntries.count;
}

- (void)tableView:(NSTableView *)tableView sortDescriptorsDidChange:(NSArray<NSSortDescriptor *> *)oldDescriptors
{
    NSSortDescriptor * const descriptor = tableView.sortDescriptors.firstObject;
    if (descriptor.key == nil) {
        return;
    }
    _sortKey = descriptor.key;
    _sortAscending = descriptor.ascending;
    NSUserDefaults * const defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:_sortKey forKey:VLCVideoFoldersSortKeyDefaultsKey];
    [defaults setBool:_sortAscending forKey:VLCVideoFoldersSortAscendingDefaultsKey];
    [self applyFilterAndSort];
}

// MARK: - NSTableViewDelegate

- (nullable NSView *)tableView:(NSTableView *)tableView
            viewForTableColumn:(nullable NSTableColumn *)tableColumn
                           row:(NSInteger)row
{
    VLCLibraryVideoFoldersEntry * const entry = [self entryAtRow:row];
    NSString * const identifier = tableColumn.identifier;
    if (entry == nil || identifier == nil) {
        return nil;
    }

    if ([identifier isEqualToString:VLCVideoFoldersThumbnailColumn]) {
        VLCLibraryVideoFoldersThumbnailCellView *cell = [tableView makeViewWithIdentifier:identifier owner:self];
        if (cell == nil) {
            cell = [[VLCLibraryVideoFoldersThumbnailCellView alloc] initWithFrame:NSZeroRect];
            cell.identifier = identifier;
        }
        [cell configureWithEntry:entry];
        return cell;
    } else if ([identifier isEqualToString:VLCVideoFoldersNameColumn]) {
        VLCLibraryVideoFoldersNameCellView *cell = [tableView makeViewWithIdentifier:identifier owner:self];
        if (cell == nil) {
            cell = [[VLCLibraryVideoFoldersNameCellView alloc] initWithFrame:NSZeroRect];
            cell.identifier = identifier;
        }
        [cell configureWithEntry:entry];
        return cell;
    } else if ([identifier isEqualToString:VLCVideoFoldersProgressColumn]) {
        VLCLibraryVideoFoldersProgressCellView *cell = [tableView makeViewWithIdentifier:identifier owner:self];
        if (cell == nil) {
            cell = [[VLCLibraryVideoFoldersProgressCellView alloc] initWithFrame:NSZeroRect];
            cell.identifier = identifier;
        }
        [cell configureWithEntry:entry];
        return cell;
    }

    VLCLibraryVideoFoldersTextCellView *cell = [tableView makeViewWithIdentifier:identifier owner:self];
    if (cell == nil) {
        cell = [[VLCLibraryVideoFoldersTextCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = identifier;
    }
    if ([identifier isEqualToString:VLCVideoFoldersDurationColumn]) {
        [cell configureWithString:entry.durationString secondary:NO];
    } else {
        [cell configureWithString:entry.lastWatchedString secondary:entry.lastWatchedDate == nil];
    }
    return cell;
}

@end
