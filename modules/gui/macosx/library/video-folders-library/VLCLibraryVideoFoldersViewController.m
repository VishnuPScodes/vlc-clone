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
#import "library/video-folders-library/VLCLibraryVideoFoldersGridItem.h"
#import "library/video-folders-library/VLCLibraryVideoFoldersNode.h"
#import "main/VLCMain.h"
#import "playqueue/VLCPlayQueueController.h"
#import "playqueue/VLCPlayerController.h"
#import "views/VLCUIUnits.h"

#import <vlc_media_library.h>

static NSString * const VLCVideoFoldersSortKeyDefaultsKey = @"VLCLibraryVideoFoldersSortKey";
static NSString * const VLCVideoFoldersSortAscendingDefaultsKey = @"VLCLibraryVideoFoldersSortAscending";
static NSString * const VLCVideoFoldersFilterDefaultsKey = @"VLCLibraryVideoFoldersFilter";
static NSString * const VLCVideoFoldersCurrentPathDefaultsKey = @"VLCLibraryVideoFoldersCurrentPath";

static const NSTimeInterval VLCVideoFoldersReloadDelay = .4;

// MARK: - Collection view forwarding double clicks, keys and context menus

@class VLCLibraryVideoFoldersCollectionView;

@protocol VLCLibraryVideoFoldersCollectionViewActions <NSObject>
- (void)collectionView:(VLCLibraryVideoFoldersCollectionView *)collectionView
activateItemAtIndexPath:(NSIndexPath *)indexPath;
- (void)collectionViewRequestsNavigationBack:(VLCLibraryVideoFoldersCollectionView *)collectionView;
- (nullable NSMenu *)collectionView:(VLCLibraryVideoFoldersCollectionView *)collectionView
        menuForItemAtIndexPath:(NSIndexPath *)indexPath;
@end

@interface VLCLibraryVideoFoldersCollectionView : NSCollectionView
@property (weak) id<VLCLibraryVideoFoldersCollectionViewActions> actionDelegate;
@end

@implementation VLCLibraryVideoFoldersCollectionView

- (nullable NSIndexPath *)indexPathForEvent:(NSEvent *)event
{
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    return [self indexPathForItemAtPoint:point];
}

- (void)mouseDown:(NSEvent *)event
{
    [super mouseDown:event];
    if (event.clickCount == 2) {
        NSIndexPath * const indexPath = [self indexPathForEvent:event];
        if (indexPath != nil) {
            [self.actionDelegate collectionView:self activateItemAtIndexPath:indexPath];
        }
    }
}

- (void)keyDown:(NSEvent *)event
{
    const unsigned short keyCode = event.keyCode;
    const NSEventModifierFlags modifiers = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;

    /* return or keypad enter: open the selected folder or play the selected video */
    if (keyCode == 36 || keyCode == 76) {
        NSIndexPath * const indexPath = self.selectionIndexPaths.anyObject;
        if (indexPath != nil) {
            [self.actionDelegate collectionView:self activateItemAtIndexPath:indexPath];
        }
        return;
    }
    /* delete, cmd+[ or cmd+up arrow: go to the parent folder */
    if (keyCode == 51 ||
        (keyCode == 33 && modifiers == NSEventModifierFlagCommand) ||
        (keyCode == 126 && (modifiers & NSEventModifierFlagCommand))) {
        [self.actionDelegate collectionViewRequestsNavigationBack:self];
        return;
    }
    [super keyDown:event];
}

- (nullable NSMenu *)menuForEvent:(NSEvent *)event
{
    NSIndexPath * const indexPath = [self indexPathForEvent:event];
    if (indexPath == nil) {
        return nil;
    }
    self.selectionIndexPaths = [NSSet setWithObject:indexPath];
    return [self.actionDelegate collectionView:self menuForItemAtIndexPath:indexPath];
}

@end

// MARK: - View controller

@interface VLCLibraryVideoFoldersViewController () <NSCollectionViewDataSource,
                                                    NSCollectionViewDelegate,
                                                    VLCLibraryVideoFoldersCollectionViewActions>
{
    NSView *_containerView;
    NSButton *_backButton;
    NSPathControl *_pathControl;
    NSButton *_addFolderButton;
    NSButton *_refreshButton;
    NSSegmentedControl *_filterControl;
    NSPopUpButton *_sortButton;
    NSSearchField *_searchField;
    NSTextField *_statusLabel;
    NSProgressIndicator *_scanIndicator;
    VLCLibraryVideoFoldersCollectionView *_collectionView;
    NSScrollView *_scrollView;
    NSStackView *_emptyStateView;
    NSTextField *_emptyStateLabel;
    NSButton *_emptyStateAddFolderButton;

    NSArray<VLCLibraryVideoFoldersEntry *> *_allEntries;
    NSArray<VLCMediaLibraryEntryPoint *> *_folders;
    NSArray<VLCLibraryVideoFoldersNode *> *_nodes;
    /* nil: top level, showing the library folders */
    NSString *_currentPath;
    /* folder to select after navigating back to its parent */
    NSString *_identifierToSelect;
    NSString *_sortKey;
    BOOL _sortAscending;
    VLCLibraryVideoFoldersFilter _filter;
    NSUInteger _fetchGeneration;
    BOOL _reloadScheduled;
    BOOL _scanning;
    BOOL _initialFetchDone;
    /* path of a folder just added, to open once the media library knows it */
    NSString *_pendingFolderToOpen;
}
@end

@implementation VLCLibraryVideoFoldersViewController

- (instancetype)initWithLibraryWindow:(VLCLibraryWindow *)libraryWindow
{
    self = [super initWithLibraryWindow:libraryWindow];
    if (self) {
        _allEntries = @[];
        _folders = @[];
        _nodes = @[];

        NSUserDefaults * const defaults = NSUserDefaults.standardUserDefaults;
        NSString * const storedSortKey = [defaults stringForKey:VLCVideoFoldersSortKeyDefaultsKey];
        _sortKey = [self.class.sortKeys containsObject:storedSortKey] ? storedSortKey : VLCLibraryVideoFoldersSortKeyName;
        _sortAscending = [defaults objectForKey:VLCVideoFoldersSortAscendingDefaultsKey] != nil
            ? [defaults boolForKey:VLCVideoFoldersSortAscendingDefaultsKey]
            : YES;
        const NSInteger storedFilter = [defaults integerForKey:VLCVideoFoldersFilterDefaultsKey];
        _filter = (storedFilter >= VLCLibraryVideoFoldersFilterAll &&
                   storedFilter <= VLCLibraryVideoFoldersFilterCompleted)
            ? (VLCLibraryVideoFoldersFilter)storedFilter
            : VLCLibraryVideoFoldersFilterAll;
        _currentPath = [defaults stringForKey:VLCVideoFoldersCurrentPathDefaultsKey];

        [self setupViews];
        [self connect];
    }
    return self;
}

- (void)dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

+ (NSArray<NSString *> *)sortKeys
{
    return @[VLCLibraryVideoFoldersSortKeyName,
             VLCLibraryVideoFoldersSortKeyDuration,
             VLCLibraryVideoFoldersSortKeyProgress,
             VLCLibraryVideoFoldersSortKeyLastWatched];
}

+ (NSArray<NSString *> *)sortTitles
{
    return @[_NS("Name"), _NS("Duration"), _NS("Watching Progress"), _NS("Last Watched")];
}

// MARK: - View setup

- (NSButton *)toolbarButtonWithTitle:(NSString *)title symbol:(NSString *)symbol action:(SEL)action
{
    NSButton * const button = [NSButton buttonWithTitle:title target:self action:action];
    button.bezelStyle = NSBezelStyleRounded;
    if (@available(macOS 11.0, *)) {
        button.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
        button.imagePosition = title.length > 0 ? NSImageLeading : NSImageOnly;
    }
    return button;
}

- (void)setupViews
{
    _containerView = [[NSView alloc] init];
    _containerView.translatesAutoresizingMaskIntoConstraints = NO;

    // First row: navigation and folder management
    _backButton = [self toolbarButtonWithTitle:@"" symbol:@"chevron.left" action:@selector(goBack:)];
    if (@available(macOS 11.0, *)) {
    } else {
        _backButton.title = @"‹";
    }
    _backButton.toolTip = _NS("Back to the parent folder");

    _pathControl = [[NSPathControl alloc] init];
    _pathControl.translatesAutoresizingMaskIntoConstraints = NO;
    _pathControl.pathStyle = NSPathStyleStandard;
    _pathControl.target = self;
    _pathControl.action = @selector(pathControlClicked:);
    _pathControl.focusRingType = NSFocusRingTypeNone;
    _pathControl.font = [NSFont systemFontOfSize:NSFont.systemFontSize + 1. weight:NSFontWeightSemibold];
    [_pathControl setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                           forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_pathControl setContentHuggingPriority:NSLayoutPriorityDefaultLow
                             forOrientation:NSLayoutConstraintOrientationHorizontal];

    _addFolderButton = [self toolbarButtonWithTitle:_NS("Add Folder…")
                                             symbol:@"folder.badge.plus"
                                             action:@selector(addFolder:)];
    _addFolderButton.toolTip = _NS("Add a folder from your Mac: all the videos inside it become available here");
    _refreshButton = [self toolbarButtonWithTitle:_NS("Refresh")
                                           symbol:@"arrow.clockwise"
                                           action:@selector(refreshAllFolders:)];
    _refreshButton.toolTip = _NS("Scan the folders again for added or removed videos");

    NSStackView * const navigationRow = [NSStackView stackViewWithViews:@[_backButton,
                                                                          _pathControl,
                                                                          _addFolderButton,
                                                                          _refreshButton]];
    navigationRow.translatesAutoresizingMaskIntoConstraints = NO;
    navigationRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    navigationRow.alignment = NSLayoutAttributeCenterY;
    navigationRow.spacing = 8.;

    // Second row: filter, status, sort and search
    _filterControl = [NSSegmentedControl segmentedControlWithLabels:@[_NS("All"),
                                                                      _NS("Not Started"),
                                                                      _NS("In Progress"),
                                                                      _NS("Completed")]
                                                       trackingMode:NSSegmentSwitchTrackingSelectOne
                                                             target:self
                                                             action:@selector(filterChanged:)];
    _filterControl.selectedSegment = _filter;

    _statusLabel = [NSTextField labelWithString:@""];
    _statusLabel.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    _statusLabel.textColor = NSColor.secondaryLabelColor;
    _statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_statusLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow - 1
                                           forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_statusLabel setContentHuggingPriority:NSLayoutPriorityDefaultLow - 1
                             forOrientation:NSLayoutConstraintOrientationHorizontal];

    _scanIndicator = [[NSProgressIndicator alloc] init];
    _scanIndicator.style = NSProgressIndicatorStyleSpinning;
    _scanIndicator.controlSize = NSControlSizeSmall;
    _scanIndicator.displayedWhenStopped = NO;

    _sortButton = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    _sortButton.toolTip = _NS("Sort videos");
    [self rebuildSortMenu];

    _searchField = [[NSSearchField alloc] init];
    _searchField.placeholderString = _NS("Search videos in this folder");
    _searchField.target = self;
    _searchField.action = @selector(searchChanged:);
    [_searchField.widthAnchor constraintGreaterThanOrEqualToConstant:170.].active = YES;
    [_searchField.widthAnchor constraintLessThanOrEqualToConstant:260.].active = YES;

    NSStackView * const optionsRow = [NSStackView stackViewWithViews:@[_filterControl,
                                                                       _scanIndicator,
                                                                       _statusLabel,
                                                                       _sortButton,
                                                                       _searchField]];
    optionsRow.translatesAutoresizingMaskIntoConstraints = NO;
    optionsRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    optionsRow.alignment = NSLayoutAttributeCenterY;
    optionsRow.spacing = 10.;
    [optionsRow setCustomSpacing:6. afterView:_scanIndicator];

    // Grid
    NSCollectionViewFlowLayout * const layout = [[NSCollectionViewFlowLayout alloc] init];
    layout.itemSize = VLCLibraryVideoFoldersGridItem.itemSize;
    layout.minimumInteritemSpacing = 12.;
    layout.minimumLineSpacing = 16.;
    layout.sectionInset = NSEdgeInsetsMake(8., 12., 16., 12.);

    _collectionView = [[VLCLibraryVideoFoldersCollectionView alloc] init];
    _collectionView.collectionViewLayout = layout;
    _collectionView.dataSource = self;
    _collectionView.delegate = self;
    _collectionView.actionDelegate = self;
    _collectionView.selectable = YES;
    _collectionView.allowsMultipleSelection = NO;
    _collectionView.allowsEmptySelection = YES;
    _collectionView.backgroundColors = @[NSColor.clearColor];
    [_collectionView registerClass:VLCLibraryVideoFoldersGridItem.class
             forItemWithIdentifier:VLCLibraryVideoFoldersGridItemIdentifier];

    _scrollView = [[NSScrollView alloc] init];
    _scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _scrollView.documentView = _collectionView;
    _scrollView.hasVerticalScroller = YES;
    _scrollView.hasHorizontalScroller = NO;
    _scrollView.autohidesScrollers = YES;
    _scrollView.borderType = NSNoBorder;
    _scrollView.drawsBackground = NO;
    /* Leave room for the floating controls bar at the bottom of the window */
    _scrollView.automaticallyAdjustsContentInsets = NO;
    _scrollView.contentInsets =
        NSEdgeInsetsMake(0., 0., VLCUIUnits.libraryWindowControlsBarHeight + VLCUIUnits.largeSpacing * 2, 0.);

    // Empty state
    _emptyStateLabel = [NSTextField wrappingLabelWithString:@""];
    _emptyStateLabel.alignment = NSTextAlignmentCenter;
    _emptyStateLabel.textColor = NSColor.secondaryLabelColor;
    _emptyStateLabel.font = [NSFont systemFontOfSize:NSFont.systemFontSize + 2.];
    [_emptyStateLabel.widthAnchor constraintLessThanOrEqualToConstant:440.].active = YES;
    _emptyStateAddFolderButton = [NSButton buttonWithTitle:_NS("Choose a Folder…")
                                                    target:self
                                                    action:@selector(addFolder:)];
    _emptyStateAddFolderButton.keyEquivalent = @"\r";
    _emptyStateView = [NSStackView stackViewWithViews:@[_emptyStateLabel, _emptyStateAddFolderButton]];
    _emptyStateView.translatesAutoresizingMaskIntoConstraints = NO;
    _emptyStateView.orientation = NSUserInterfaceLayoutOrientationVertical;
    _emptyStateView.spacing = 14.;
    _emptyStateView.hidden = YES;

    [_containerView addSubview:navigationRow];
    [_containerView addSubview:optionsRow];
    [_containerView addSubview:_scrollView];
    [_containerView addSubview:_emptyStateView];

    [NSLayoutConstraint activateConstraints:@[
        [navigationRow.topAnchor constraintEqualToAnchor:_containerView.topAnchor
                                                constant:VLCUIUnits.libraryWindowContentSafeTopInset + VLCUIUnits.mediumSpacing],
        [navigationRow.leadingAnchor constraintEqualToAnchor:_containerView.leadingAnchor constant:16.],
        [navigationRow.trailingAnchor constraintEqualToAnchor:_containerView.trailingAnchor constant:-16.],

        [optionsRow.topAnchor constraintEqualToAnchor:navigationRow.bottomAnchor constant:8.],
        [optionsRow.leadingAnchor constraintEqualToAnchor:navigationRow.leadingAnchor],
        [optionsRow.trailingAnchor constraintEqualToAnchor:navigationRow.trailingAnchor],

        [_scrollView.topAnchor constraintEqualToAnchor:optionsRow.bottomAnchor constant:8.],
        [_scrollView.leadingAnchor constraintEqualToAnchor:_containerView.leadingAnchor constant:4.],
        [_scrollView.trailingAnchor constraintEqualToAnchor:_containerView.trailingAnchor constant:-4.],
        [_scrollView.bottomAnchor constraintEqualToAnchor:_containerView.bottomAnchor],

        [_emptyStateView.centerXAnchor constraintEqualToAnchor:_scrollView.centerXAnchor],
        [_emptyStateView.centerYAnchor constraintEqualToAnchor:_scrollView.centerYAnchor constant:-40.],
        [_emptyStateView.leadingAnchor constraintGreaterThanOrEqualToAnchor:_containerView.leadingAnchor constant:24.],
    ]];

    [self updateNavigationControls];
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
    [self.libraryWindow makeFirstResponder:_collectionView];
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
    _folders = visibleFolders.copy;

    /* A folder was just added: open it as soon as the media library knows it */
    if (_pendingFolderToOpen != nil && [self libraryFolderContainingPath:_pendingFolderToOpen] != nil) {
        NSString * const path = _pendingFolderToOpen;
        _pendingFolderToOpen = nil;
        [self navigateToPath:path];
        return;
    }

    /* The current folder was removed from the library */
    if (_currentPath != nil && _initialFetchDone && [self libraryFolderContainingPath:_currentPath] == nil) {
        [self navigateToPath:nil];
        return;
    }
    [self rebuildNodes];
}

- (nullable VLCMediaLibraryEntryPoint *)libraryFolderContainingPath:(NSString *)path
{
    for (VLCMediaLibraryEntryPoint * const folder in _folders) {
        NSString * const folderPath = [VLCLibraryVideoFoldersNode pathOfLibraryFolder:folder];
        if (folderPath != nil && [VLCLibraryVideoFoldersNode path:path isWithinFolder:folderPath]) {
            return folder;
        }
    }
    return nil;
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
                /* The media library identifies media by their file, but guard
                 * against duplicates if overlapping folders were added. */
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
            if (self->_currentPath != nil && [self libraryFolderContainingPath:self->_currentPath] == nil) {
                [self navigateToPath:nil];
            } else {
                [self rebuildNodes];
            }
        });
    });
}

- (void)rebuildNodes
{
    NSString *selectedIdentifier = _identifierToSelect;
    _identifierToSelect = nil;
    if (selectedIdentifier == nil) {
        NSIndexPath * const selection = _collectionView.selectionIndexPaths.anyObject;
        if (selection != nil && (NSUInteger)selection.item < _nodes.count) {
            selectedIdentifier = _nodes[(NSUInteger)selection.item].identifier;
        }
    }

    _nodes = [VLCLibraryVideoFoldersNode nodesAtPath:_currentPath
                                         withEntries:_allEntries
                                      libraryFolders:_folders
                                              filter:_filter
                                        searchString:_searchField.stringValue
                                             sortKey:_sortKey
                                           ascending:_sortAscending];
    [_collectionView reloadData];

    if (selectedIdentifier != nil) {
        const NSUInteger index = [_nodes indexOfObjectPassingTest:^BOOL(VLCLibraryVideoFoldersNode * const node,
                                                                        const NSUInteger __unused idx,
                                                                        BOOL * const __unused stop) {
            return [node.identifier isEqualToString:selectedIdentifier];
        }];
        if (index != NSNotFound) {
            NSIndexPath * const indexPath = [NSIndexPath indexPathForItem:(NSInteger)index inSection:0];
            NSSet<NSIndexPath *> * const indexPaths = [NSSet setWithObject:indexPath];
            _collectionView.selectionIndexPaths = indexPaths;
            [_collectionView scrollToItemsAtIndexPaths:indexPaths scrollPosition:NSCollectionViewScrollPositionNearestHorizontalEdge];
        }
    }

    [self updateStatus];
    [self updateEmptyState];
}

- (nullable VLCLibraryVideoFoldersNode *)nodeAtIndexPath:(nullable NSIndexPath *)indexPath
{
    if (indexPath == nil || indexPath.item < 0 || (NSUInteger)indexPath.item >= _nodes.count) {
        return nil;
    }
    return _nodes[(NSUInteger)indexPath.item];
}

- (nullable VLCLibraryVideoFoldersNode *)selectedNode
{
    return [self nodeAtIndexPath:_collectionView.selectionIndexPaths.anyObject];
}

// MARK: - Navigation

- (void)navigateToPath:(nullable NSString *)path
{
    NSString * const previousPath = _currentPath;
    _currentPath = path.length > 0 ? path : nil;
    if (_currentPath != nil) {
        [NSUserDefaults.standardUserDefaults setObject:_currentPath forKey:VLCVideoFoldersCurrentPathDefaultsKey];
    } else {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:VLCVideoFoldersCurrentPathDefaultsKey];
    }

    /* When going up, select the folder we came from */
    if (previousPath != nil &&
        (_currentPath == nil || [VLCLibraryVideoFoldersNode path:previousPath isWithinFolder:_currentPath])) {
        NSString *childPath = previousPath;
        if (_currentPath != nil) {
            NSString * const prefix = [_currentPath stringByAppendingString:@"/"];
            if ([previousPath hasPrefix:prefix]) {
                NSString * const firstComponent =
                    [[previousPath substringFromIndex:prefix.length] componentsSeparatedByString:@"/"].firstObject;
                childPath = [prefix stringByAppendingString:firstComponent ?: @""];
            }
        } else {
            VLCMediaLibraryEntryPoint * const libraryFolder = [self libraryFolderContainingPath:previousPath];
            NSString * const libraryFolderPath = libraryFolder != nil
                ? [VLCLibraryVideoFoldersNode pathOfLibraryFolder:libraryFolder]
                : nil;
            childPath = libraryFolderPath ?: previousPath;
        }
        _identifierToSelect = [@"folder:" stringByAppendingString:childPath];
    }

    _searchField.stringValue = @"";
    _collectionView.selectionIndexPaths = [NSSet set];
    [self updateNavigationControls];
    [self rebuildNodes];
    [_collectionView scrollPoint:NSZeroPoint];
    if (_identifierToSelect == nil && _nodes.count > 0) {
        [_collectionView scrollToItemsAtIndexPaths:[NSSet setWithObject:[NSIndexPath indexPathForItem:0 inSection:0]]
                                    scrollPosition:NSCollectionViewScrollPositionTop];
    }
}

- (nullable NSString *)parentPathOfCurrentPath
{
    if (_currentPath == nil) {
        return nil;
    }
    VLCMediaLibraryEntryPoint * const libraryFolder = [self libraryFolderContainingPath:_currentPath];
    NSString * const libraryFolderPath = libraryFolder != nil
        ? [VLCLibraryVideoFoldersNode pathOfLibraryFolder:libraryFolder]
        : nil;
    if (libraryFolderPath == nil || [libraryFolderPath isEqualToString:_currentPath]) {
        return nil;
    }
    return _currentPath.stringByDeletingLastPathComponent;
}

- (void)updateNavigationControls
{
    _backButton.enabled = _currentPath != nil;

    NSMutableArray<NSPathControlItem *> * const items = [NSMutableArray array];
    NSPathControlItem * const rootItem = [[NSPathControlItem alloc] init];
    rootItem.title = _NS("Video Library");
    if (@available(macOS 11.0, *)) {
        rootItem.image = [NSImage imageWithSystemSymbolName:@"play.rectangle.on.rectangle"
                                   accessibilityDescription:nil];
    }
    [items addObject:rootItem];

    if (_currentPath != nil) {
        VLCMediaLibraryEntryPoint * const libraryFolder = [self libraryFolderContainingPath:_currentPath];
        NSString * const libraryFolderPath = libraryFolder != nil
            ? [VLCLibraryVideoFoldersNode pathOfLibraryFolder:libraryFolder]
            : _currentPath;
        NSMutableArray<NSString *> * const components = [NSMutableArray arrayWithObject:libraryFolderPath.lastPathComponent];
        if ([_currentPath hasPrefix:[libraryFolderPath stringByAppendingString:@"/"]]) {
            NSString * const relative = [_currentPath substringFromIndex:libraryFolderPath.length + 1];
            [components addObjectsFromArray:[relative componentsSeparatedByString:@"/"]];
        }
        for (NSString * const component in components) {
            if (component.length == 0) {
                continue;
            }
            NSPathControlItem * const item = [[NSPathControlItem alloc] init];
            item.title = component;
            item.image = [NSImage imageNamed:NSImageNameFolder];
            [items addObject:item];
        }
    }
    _pathControl.pathItems = items;
}

- (IBAction)pathControlClicked:(id)sender
{
    NSPathControlItem * const clickedItem = _pathControl.clickedPathItem;
    const NSUInteger index = clickedItem != nil ? [_pathControl.pathItems indexOfObject:clickedItem] : NSNotFound;
    if (index == NSNotFound) {
        return;
    }
    if (index == 0 || _currentPath == nil) {
        [self navigateToPath:nil];
        return;
    }

    VLCMediaLibraryEntryPoint * const libraryFolder = [self libraryFolderContainingPath:_currentPath];
    NSString *path = libraryFolder != nil ? [VLCLibraryVideoFoldersNode pathOfLibraryFolder:libraryFolder] : nil;
    if (path == nil) {
        [self navigateToPath:nil];
        return;
    }
    /* item 1 is the library folder, the following ones its subfolders */
    NSString * const relative = [_currentPath hasPrefix:[path stringByAppendingString:@"/"]]
        ? [_currentPath substringFromIndex:path.length + 1]
        : @"";
    NSArray<NSString *> * const components = relative.length > 0 ? [relative componentsSeparatedByString:@"/"] : @[];
    for (NSUInteger i = 0; i + 1 < index && i < components.count; i++) {
        path = [path stringByAppendingPathComponent:components[i]];
    }
    if (![path isEqualToString:_currentPath]) {
        [self navigateToPath:path];
    }
}

- (IBAction)goBack:(id)sender
{
    if (_currentPath == nil) {
        return;
    }
    [self navigateToPath:[self parentPathOfCurrentPath]];
}

// MARK: - Status & empty state

- (void)updateStatus
{
    NSMutableArray<NSString *> * const components = [NSMutableArray array];
    NSUInteger folderCount = 0;
    NSUInteger videoCount = 0;
    for (VLCLibraryVideoFoldersNode * const node in _nodes) {
        if (node.isFolder) {
            folderCount++;
        } else {
            videoCount++;
        }
    }

    if (_searchField.stringValue.length > 0) {
        [components addObject:videoCount == 1
            ? _NS("1 result")
            : [NSString stringWithFormat:_NS("%lu results"), (unsigned long)videoCount]];
    } else {
        if (folderCount > 0) {
            [components addObject:folderCount == 1
                ? _NS("1 folder")
                : [NSString stringWithFormat:_NS("%lu folders"), (unsigned long)folderCount]];
        }
        if (_currentPath != nil) {
            [components addObject:videoCount == 1
                ? _NS("1 video")
                : [NSString stringWithFormat:_NS("%lu videos"), (unsigned long)videoCount]];
        } else {
            [components addObject:_allEntries.count == 1
                ? _NS("1 video in total")
                : [NSString stringWithFormat:_NS("%lu videos in total"), (unsigned long)_allEntries.count]];
        }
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
    if (_nodes.count > 0 || !_initialFetchDone) {
        _emptyStateView.hidden = YES;
        return;
    }

    _emptyStateAddFolderButton.hidden = YES;
    if (_folders.count == 0) {
        _emptyStateLabel.stringValue =
            _NS("Choose a folder on your Mac.\nAll the videos inside it, and in its subfolders, will appear here with your watching progress.");
        _emptyStateAddFolderButton.hidden = NO;
    } else if (_searchField.stringValue.length > 0) {
        _emptyStateLabel.stringValue = _NS("No videos match your search in this folder.");
    } else if (_filter != VLCLibraryVideoFoldersFilterAll) {
        _emptyStateLabel.stringValue = _NS("No videos in this folder match the selected filter.");
    } else {
        _emptyStateLabel.stringValue = _scanning
            ? _NS("Scanning for videos…")
            : _NS("No videos were found in this folder.\nUse Refresh after adding new videos.");
    }
    _emptyStateView.hidden = NO;
}

// MARK: - Sorting, filtering, searching

- (void)rebuildSortMenu
{
    NSMenu * const menu = _sortButton.menu;
    [menu removeAllItems];

    NSArray<NSString *> * const keys = self.class.sortKeys;
    NSArray<NSString *> * const titles = self.class.sortTitles;
    const NSUInteger currentIndex = [keys indexOfObject:_sortKey];
    NSString * const currentTitle = currentIndex != NSNotFound ? titles[currentIndex] : titles.firstObject;
    [menu addItemWithTitle:[NSString stringWithFormat:_NS("Sort: %@ %@"), currentTitle, _sortAscending ? @"↑" : @"↓"]
                    action:NULL
             keyEquivalent:@""];

    for (NSUInteger i = 0; i < keys.count; i++) {
        NSMenuItem * const item = [[NSMenuItem alloc] initWithTitle:titles[i]
                                                             action:@selector(sortKeySelected:)
                                                      keyEquivalent:@""];
        item.target = self;
        item.representedObject = keys[i];
        item.state = [keys[i] isEqualToString:_sortKey] ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:item];
    }
    [menu addItem:NSMenuItem.separatorItem];
    for (NSNumber * const ascending in @[@YES, @NO]) {
        NSMenuItem * const item = [[NSMenuItem alloc] initWithTitle:ascending.boolValue ? _NS("Ascending") : _NS("Descending")
                                                             action:@selector(sortOrderSelected:)
                                                      keyEquivalent:@""];
        item.target = self;
        item.representedObject = ascending;
        item.state = ascending.boolValue == _sortAscending ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:item];
    }
}

- (void)applySortChange
{
    NSUserDefaults * const defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:_sortKey forKey:VLCVideoFoldersSortKeyDefaultsKey];
    [defaults setBool:_sortAscending forKey:VLCVideoFoldersSortAscendingDefaultsKey];
    [self rebuildSortMenu];
    [self rebuildNodes];
}

- (IBAction)sortKeySelected:(NSMenuItem *)sender
{
    NSString * const key = sender.representedObject;
    if (![key isKindOfClass:NSString.class]) {
        return;
    }
    if (![key isEqualToString:_sortKey]) {
        _sortKey = key;
        /* Name sorts A-Z first, the others (longest, most watched, most
         * recent) from the highest value first */
        _sortAscending = [key isEqualToString:VLCLibraryVideoFoldersSortKeyName];
    }
    [self applySortChange];
}

- (IBAction)sortOrderSelected:(NSMenuItem *)sender
{
    _sortAscending = [sender.representedObject boolValue];
    [self applySortChange];
}

- (IBAction)filterChanged:(id)sender
{
    const NSInteger selected = _filterControl.selectedSegment;
    _filter = (selected >= VLCLibraryVideoFoldersFilterAll && selected <= VLCLibraryVideoFoldersFilterCompleted)
        ? (VLCLibraryVideoFoldersFilter)selected
        : VLCLibraryVideoFoldersFilterAll;
    [NSUserDefaults.standardUserDefaults setInteger:_filter forKey:VLCVideoFoldersFilterDefaultsKey];
    [self rebuildNodes];
}

- (IBAction)searchChanged:(id)sender
{
    [self rebuildNodes];
}

// MARK: - Folder management

- (IBAction)addFolder:(id)sender
{
    NSOpenPanel * const openPanel = [NSOpenPanel openPanel];
    openPanel.title = _NS("Choose a Folder with Videos");
    openPanel.prompt = _NS("Choose");
    openPanel.message = _NS("All the videos inside the selected folders and their subfolders will be available in the Video Library. No files are moved or modified.");
    openPanel.canChooseFiles = NO;
    openPanel.canChooseDirectories = YES;
    openPanel.allowsMultipleSelection = YES;
    openPanel.canCreateDirectories = NO;

    [openPanel beginSheetModalForWindow:self.libraryWindow completionHandler:^(const NSModalResponse response) {
        if (response != NSModalResponseOK) {
            return;
        }
        VLCLibraryController * const libraryController = VLCMain.sharedInstance.libraryController;
        NSString *folderToOpen = nil;
        for (NSURL * const url in openPanel.URLs) {
            NSString * const path = url.URLByStandardizingPath.path;
            if (path.length == 0) {
                continue;
            }
            if (folderToOpen == nil) {
                folderToOpen = path;
            }
            if ([self libraryFolderContainingPath:path] != nil) {
                continue; // already available through a library folder
            }
            const int result = [libraryController addFolderWithFileURL:url];
            if (result != VLC_SUCCESS) {
                msg_Warn(getIntf(), "Video Library: could not add folder %s (%i)", path.UTF8String, result);
            }
        }
        self->_scanning = YES;
        if (folderToOpen != nil) {
            if ([self libraryFolderContainingPath:folderToOpen] != nil) {
                [self navigateToPath:folderToOpen];
            } else {
                self->_pendingFolderToOpen = folderToOpen;
            }
        }
        [self updateStatus];
        [self updateEmptyState];
    }];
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

- (IBAction)refreshLibraryFolder:(NSMenuItem *)sender
{
    VLCMediaLibraryEntryPoint * const folder = sender.representedObject;
    NSURL * const folderURL = [NSURL URLWithString:folder.MRL];
    if (folderURL != nil) {
        [VLCMain.sharedInstance.libraryController reloadFolderWithFileURL:folderURL];
    }
}

- (IBAction)showPathInFinder:(NSMenuItem *)sender
{
    NSString * const path = sender.representedObject;
    if ([path isKindOfClass:NSString.class] && [NSFileManager.defaultManager fileExistsAtPath:path]) {
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:path]]];
    } else {
        NSBeep();
    }
}

- (IBAction)removeLibraryFolder:(NSMenuItem *)sender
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

// MARK: - Video actions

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

- (IBAction)playSelectedVideo:(id)sender
{
    VLCLibraryVideoFoldersNode * const node = self.selectedNode;
    if (node.entry != nil) {
        [self playEntry:node.entry fromBeginning:NO];
    }
}

- (IBAction)playSelectedVideoFromBeginning:(id)sender
{
    VLCLibraryVideoFoldersNode * const node = self.selectedNode;
    if (node.entry != nil) {
        [self playEntry:node.entry fromBeginning:YES];
    }
}

- (IBAction)markSelectedVideoAsNotStarted:(id)sender
{
    VLCLibraryVideoFoldersNode * const node = self.selectedNode;
    if (node.entry != nil) {
        [node.entry.mediaItem markAsUnplayed];
        [self scheduleReload];
    }
}

- (IBAction)openSelectedFolder:(id)sender
{
    VLCLibraryVideoFoldersNode * const node = self.selectedNode;
    if (node.isFolder && node.folderPath != nil) {
        [self navigateToPath:node.folderPath];
    }
}

// MARK: - VLCLibraryVideoFoldersCollectionViewActions

- (void)collectionView:(VLCLibraryVideoFoldersCollectionView *)collectionView
activateItemAtIndexPath:(NSIndexPath *)indexPath
{
    VLCLibraryVideoFoldersNode * const node = [self nodeAtIndexPath:indexPath];
    if (node == nil) {
        return;
    }
    if (node.isFolder) {
        if (node.folderIsUnavailable) {
            NSBeep();
            return;
        }
        [self navigateToPath:node.folderPath];
    } else if (node.entry != nil) {
        [self playEntry:node.entry fromBeginning:NO];
    }
}

- (void)collectionViewRequestsNavigationBack:(VLCLibraryVideoFoldersCollectionView *)collectionView
{
    [self goBack:nil];
}

- (NSMenuItem *)menuItemWithTitle:(NSString *)title action:(SEL)action representedObject:(nullable id)object
{
    NSMenuItem * const item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
    item.target = self;
    item.representedObject = object;
    return item;
}

- (nullable NSMenu *)collectionView:(VLCLibraryVideoFoldersCollectionView *)collectionView
             menuForItemAtIndexPath:(NSIndexPath *)indexPath
{
    VLCLibraryVideoFoldersNode * const node = [self nodeAtIndexPath:indexPath];
    if (node == nil) {
        return nil;
    }

    NSMenu * const menu = [[NSMenu alloc] init];
    if (node.isFolder) {
        if (!node.folderIsUnavailable) {
            [menu addItem:[self menuItemWithTitle:_NS("Open") action:@selector(openSelectedFolder:) representedObject:nil]];
        }
        [menu addItem:[self menuItemWithTitle:_NS("Show in Finder")
                                       action:@selector(showPathInFinder:)
                            representedObject:node.folderPath]];
        if (node.libraryFolder != nil) {
            [menu addItem:NSMenuItem.separatorItem];
            [menu addItem:[self menuItemWithTitle:_NS("Refresh")
                                           action:@selector(refreshLibraryFolder:)
                                representedObject:node.libraryFolder]];
            [menu addItem:[self menuItemWithTitle:_NS("Remove from Video Library…")
                                           action:@selector(removeLibraryFolder:)
                                representedObject:node.libraryFolder]];
        }
        return menu;
    }

    VLCLibraryVideoFoldersEntry * const entry = node.entry;
    const BOOL inProgress = entry.watchState == VLCLibraryVideoWatchStateInProgress;
    [menu addItem:[self menuItemWithTitle:inProgress ? _NS("Resume") : _NS("Play")
                                   action:@selector(playSelectedVideo:)
                        representedObject:nil]];
    if (inProgress) {
        [menu addItem:[self menuItemWithTitle:_NS("Play from Beginning")
                                       action:@selector(playSelectedVideoFromBeginning:)
                            representedObject:nil]];
    }
    if (entry.watchState != VLCLibraryVideoWatchStateNotStarted) {
        [menu addItem:[self menuItemWithTitle:_NS("Mark as Not Started")
                                       action:@selector(markSelectedVideoAsNotStarted:)
                            representedObject:nil]];
    }
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItem:[self menuItemWithTitle:_NS("Show in Finder")
                                   action:@selector(showPathInFinder:)
                        representedObject:entry.fileURL.isFileURL ? entry.fileURL.path : nil]];
    return menu;
}

// MARK: - NSCollectionViewDataSource

- (NSInteger)collectionView:(NSCollectionView *)collectionView numberOfItemsInSection:(NSInteger)section
{
    return (NSInteger)_nodes.count;
}

- (NSCollectionViewItem *)collectionView:(NSCollectionView *)collectionView
     itemForRepresentedObjectAtIndexPath:(NSIndexPath *)indexPath
{
    VLCLibraryVideoFoldersGridItem * const item =
        [collectionView makeItemWithIdentifier:VLCLibraryVideoFoldersGridItemIdentifier forIndexPath:indexPath];
    VLCLibraryVideoFoldersNode * const node = [self nodeAtIndexPath:indexPath];
    if (node != nil) {
        [item configureWithNode:node scanning:_scanning];
    }
    return item;
}

@end
