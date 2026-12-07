/*****************************************************************************
 * VLCLibraryVideoFoldersGridItem.m: MacOS X interface module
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

#import "VLCLibraryVideoFoldersGridItem.h"

#import <QuartzCore/QuartzCore.h>

#import "extensions/NSImage+VLCAdditions.h"
#import "extensions/NSString+Helpers.h"
#import "library/VLCLibraryDataTypes.h"
#import "library/VLCLibraryImageCache.h"
#import "library/video-folders-library/VLCLibraryVideoFoldersNode.h"

NSUserInterfaceItemIdentifier const VLCLibraryVideoFoldersGridItemIdentifier = @"VLCLibraryVideoFoldersGridItem";

static const CGFloat VLCGridItemWidth = 224.;
static const CGFloat VLCGridThumbnailHeight = 126.; // 16:9
static const CGFloat VLCGridTextAreaHeight = 58.;
static const CGFloat VLCGridProgressLineHeight = 4.;

static NSColor *VLCGridAccentColor(void)
{
    if (@available(macOS 10.14, *)) {
        return NSColor.controlAccentColor;
    }
    return NSColor.systemBlueColor;
}

static NSTextField *VLCGridMakeLabel(NSFont *font, NSColor *color)
{
    NSTextField * const label = [NSTextField labelWithString:@""];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = font;
    label.textColor = color;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.maximumNumberOfLines = 1;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    return label;
}

// MARK: - Progress line

@interface VLCLibraryVideoFoldersProgressLine : NSView
@property (nonatomic) double fraction;
@property (nonatomic, copy) NSColor *fillColor;
@end

@implementation VLCLibraryVideoFoldersProgressLine

- (void)setFraction:(double)fraction
{
    _fraction = MIN(1., MAX(0., fraction));
    self.needsDisplay = YES;
}

- (void)setFillColor:(NSColor *)fillColor
{
    _fillColor = [fillColor copy];
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect
{
    const NSRect bounds = self.bounds;
    [[NSColor colorWithWhite:1. alpha:.35] setFill];
    NSRectFill(bounds);
    if (self.fraction <= 0.) {
        return;
    }
    NSRect fillRect = bounds;
    fillRect.size.width = round(NSWidth(bounds) * self.fraction);
    [(self.fillColor ?: NSColor.systemRedColor) setFill];
    NSRectFill(fillRect);
}

@end

// MARK: - Badge

@interface VLCLibraryVideoFoldersBadge : NSView
@property (readonly) NSTextField *label;
@end

@implementation VLCLibraryVideoFoldersBadge

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.wantsLayer = YES;
        self.layer.cornerRadius = 4.;
        self.layer.backgroundColor = [NSColor colorWithWhite:0. alpha:.72].CGColor;
        _label = VLCGridMakeLabel([NSFont monospacedDigitSystemFontOfSize:11. weight:NSFontWeightSemibold],
                                  NSColor.whiteColor);
        [self addSubview:_label];
        [NSLayoutConstraint activateConstraints:@[
            [_label.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:5.],
            [_label.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-5.],
            [_label.topAnchor constraintEqualToAnchor:self.topAnchor constant:1.],
            [_label.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-1.],
        ]];
    }
    return self;
}

@end

// MARK: - Grid item

@interface VLCLibraryVideoFoldersGridItem ()
{
    NSView *_thumbnailContainer;
    NSView *_thumbnailLayerView;
    NSImageView *_folderIconView;
    VLCLibraryVideoFoldersProgressLine *_progressLine;
    VLCLibraryVideoFoldersBadge *_durationBadge;
    VLCLibraryVideoFoldersBadge *_completedBadge;
    NSTextField *_titleLabel;
    NSTextField *_detailLabel;
    NSString *_representedIdentifier;
}
@end

@implementation VLCLibraryVideoFoldersGridItem

+ (NSSize)itemSize
{
    return NSMakeSize(VLCGridItemWidth, VLCGridThumbnailHeight + VLCGridTextAreaHeight);
}

- (void)loadView
{
    NSView * const view = [[NSView alloc] initWithFrame:NSMakeRect(0., 0., VLCGridItemWidth,
                                                                   VLCGridThumbnailHeight + VLCGridTextAreaHeight)];
    view.wantsLayer = YES;
    view.layer.cornerRadius = 8.;

    _thumbnailContainer = [[NSView alloc] init];
    _thumbnailContainer.translatesAutoresizingMaskIntoConstraints = NO;
    _thumbnailContainer.wantsLayer = YES;
    _thumbnailContainer.layer.cornerRadius = 6.;
    _thumbnailContainer.layer.masksToBounds = YES;

    /* Thumbnails fill the 16:9 area, cropping if needed, like video services do */
    _thumbnailLayerView = [[NSView alloc] init];
    _thumbnailLayerView.translatesAutoresizingMaskIntoConstraints = NO;
    _thumbnailLayerView.wantsLayer = YES;
    _thumbnailLayerView.layer.contentsGravity = kCAGravityResizeAspectFill;
    _thumbnailLayerView.layer.masksToBounds = YES;

    _folderIconView = [[NSImageView alloc] init];
    _folderIconView.translatesAutoresizingMaskIntoConstraints = NO;
    _folderIconView.imageScaling = NSImageScaleProportionallyUpOrDown;

    _progressLine = [[VLCLibraryVideoFoldersProgressLine alloc] init];
    _progressLine.translatesAutoresizingMaskIntoConstraints = NO;

    _durationBadge = [[VLCLibraryVideoFoldersBadge alloc] initWithFrame:NSZeroRect];
    _completedBadge = [[VLCLibraryVideoFoldersBadge alloc] initWithFrame:NSZeroRect];
    _completedBadge.layer.backgroundColor = [NSColor.systemGreenColor colorWithAlphaComponent:.92].CGColor;
    _completedBadge.label.stringValue = _NS("✓ Watched");

    _titleLabel = VLCGridMakeLabel([NSFont systemFontOfSize:NSFont.systemFontSize weight:NSFontWeightMedium],
                                   NSColor.labelColor);
    _titleLabel.maximumNumberOfLines = 2;
    _titleLabel.lineBreakMode = NSLineBreakByWordWrapping;
    _titleLabel.cell.truncatesLastVisibleLine = YES;
    _titleLabel.preferredMaxLayoutWidth = VLCGridItemWidth - 8.;
    _detailLabel = VLCGridMakeLabel([NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize
                                                                     weight:NSFontWeightRegular],
                                    NSColor.secondaryLabelColor);

    [view addSubview:_thumbnailContainer];
    [_thumbnailContainer addSubview:_thumbnailLayerView];
    [_thumbnailContainer addSubview:_folderIconView];
    [_thumbnailContainer addSubview:_durationBadge];
    [_thumbnailContainer addSubview:_completedBadge];
    [_thumbnailContainer addSubview:_progressLine];
    [view addSubview:_titleLabel];
    [view addSubview:_detailLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_thumbnailContainer.topAnchor constraintEqualToAnchor:view.topAnchor constant:4.],
        [_thumbnailContainer.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:4.],
        [_thumbnailContainer.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-4.],
        [_thumbnailContainer.heightAnchor constraintEqualToAnchor:_thumbnailContainer.widthAnchor multiplier:9. / 16.],

        [_thumbnailLayerView.topAnchor constraintEqualToAnchor:_thumbnailContainer.topAnchor],
        [_thumbnailLayerView.bottomAnchor constraintEqualToAnchor:_thumbnailContainer.bottomAnchor],
        [_thumbnailLayerView.leadingAnchor constraintEqualToAnchor:_thumbnailContainer.leadingAnchor],
        [_thumbnailLayerView.trailingAnchor constraintEqualToAnchor:_thumbnailContainer.trailingAnchor],

        [_folderIconView.centerXAnchor constraintEqualToAnchor:_thumbnailContainer.centerXAnchor],
        [_folderIconView.centerYAnchor constraintEqualToAnchor:_thumbnailContainer.centerYAnchor constant:-2.],
        [_folderIconView.heightAnchor constraintEqualToAnchor:_thumbnailContainer.heightAnchor multiplier:.6],
        [_folderIconView.widthAnchor constraintEqualToAnchor:_folderIconView.heightAnchor],

        [_progressLine.leadingAnchor constraintEqualToAnchor:_thumbnailContainer.leadingAnchor],
        [_progressLine.trailingAnchor constraintEqualToAnchor:_thumbnailContainer.trailingAnchor],
        [_progressLine.bottomAnchor constraintEqualToAnchor:_thumbnailContainer.bottomAnchor],
        [_progressLine.heightAnchor constraintEqualToConstant:VLCGridProgressLineHeight],

        [_durationBadge.trailingAnchor constraintEqualToAnchor:_thumbnailContainer.trailingAnchor constant:-6.],
        [_durationBadge.bottomAnchor constraintEqualToAnchor:_progressLine.topAnchor constant:-5.],

        [_completedBadge.leadingAnchor constraintEqualToAnchor:_thumbnailContainer.leadingAnchor constant:6.],
        [_completedBadge.topAnchor constraintEqualToAnchor:_thumbnailContainer.topAnchor constant:6.],

        [_titleLabel.topAnchor constraintEqualToAnchor:_thumbnailContainer.bottomAnchor constant:6.],
        [_titleLabel.leadingAnchor constraintEqualToAnchor:_thumbnailContainer.leadingAnchor constant:2.],
        [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_thumbnailContainer.trailingAnchor constant:-2.],

        [_detailLabel.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:2.],
        [_detailLabel.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_detailLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_thumbnailContainer.trailingAnchor constant:-2.],
    ]];

    self.view = view;
    self.textField = _titleLabel;
}

- (void)prepareForReuse
{
    [super prepareForReuse];
    _representedIdentifier = nil;
    _thumbnailLayerView.layer.contents = nil;
    self.view.toolTip = nil;
}

- (void)setSelected:(BOOL)selected
{
    [super setSelected:selected];
    [self updateSelectionAppearance];
}

- (void)setHighlightState:(NSCollectionViewItemHighlightState)highlightState
{
    [super setHighlightState:highlightState];
    [self updateSelectionAppearance];
}

- (void)updateSelectionAppearance
{
    const BOOL highlighted = self.selected || self.highlightState == NSCollectionViewItemHighlightForSelection;
    self.view.layer.backgroundColor = highlighted
        ? [VLCGridAccentColor() colorWithAlphaComponent:.22].CGColor
        : NSColor.clearColor.CGColor;
}

- (void)configureWithNode:(VLCLibraryVideoFoldersNode *)node scanning:(BOOL)scanning
{
    _representedIdentifier = node.identifier;
    if (node.isFolder) {
        [self configureAsFolder:node scanning:scanning];
    } else {
        [self configureAsVideo:node];
    }
    [self updateSelectionAppearance];
}

- (void)configureAsFolder:(VLCLibraryVideoFoldersNode *)node scanning:(BOOL)scanning
{
    _thumbnailLayerView.layer.contents = nil;
    _thumbnailContainer.layer.backgroundColor =
        [NSColor.secondaryLabelColor colorWithAlphaComponent:.12].CGColor;
    _folderIconView.hidden = NO;
    if (node.folderIsUnavailable) {
        if (@available(macOS 11.0, *)) {
            _folderIconView.image = [NSImage imageWithSystemSymbolName:@"externaldrive.badge.exclamationmark"
                                              accessibilityDescription:_NS("Unavailable folder")];
        } else {
            _folderIconView.image = [NSImage imageNamed:NSImageNameCaution];
        }
        if (@available(macOS 10.14, *)) {
            _folderIconView.contentTintColor = NSColor.secondaryLabelColor;
        }
    } else {
        _folderIconView.image = [NSImage imageNamed:NSImageNameFolder];
        if (@available(macOS 10.14, *)) {
            _folderIconView.contentTintColor = nil;
        }
    }
    _durationBadge.hidden = YES;
    _completedBadge.hidden = !(node.videoCount > 0 && node.completedCount == node.videoCount);
    _completedBadge.label.stringValue = _NS("✓ All watched");

    _progressLine.hidden = node.videoCount == 0 || node.watchedFraction <= 0.;
    _progressLine.fraction = node.watchedFraction;
    _progressLine.fillColor = node.completedCount == node.videoCount ? NSColor.systemGreenColor : NSColor.systemRedColor;

    _titleLabel.stringValue = node.displayName;
    _titleLabel.textColor = node.folderIsUnavailable ? NSColor.secondaryLabelColor : NSColor.labelColor;

    NSString *detail;
    if (node.folderIsUnavailable) {
        detail = _NS("Unavailable — disk or folder missing");
    } else if (node.videoCount == 0) {
        detail = scanning ? _NS("Scanning for videos…") : _NS("No videos found");
    } else {
        NSString * const videos = node.videoCount == 1
            ? _NS("1 video")
            : [NSString stringWithFormat:_NS("%lu videos"), (unsigned long)node.videoCount];
        if (node.completedCount > 0 || node.inProgressCount > 0) {
            detail = [NSString stringWithFormat:_NS("%@ · %lu watched"), videos, (unsigned long)node.completedCount];
            if (node.inProgressCount > 0) {
                detail = [detail stringByAppendingFormat:_NS(" · %lu in progress"), (unsigned long)node.inProgressCount];
            }
        } else {
            detail = videos;
        }
    }
    _detailLabel.stringValue = detail;
    self.view.toolTip = node.folderPath;
}

- (void)configureAsVideo:(VLCLibraryVideoFoldersNode *)node
{
    VLCLibraryVideoFoldersEntry * const entry = node.entry;
    _thumbnailContainer.layer.backgroundColor = NSColor.blackColor.CGColor;
    _folderIconView.hidden = YES;
    _thumbnailLayerView.layer.contents = NSImage.VLCPlaceholderVideoImage;

    NSString * const identifier = node.identifier;
    __weak typeof(self) weakSelf = self;
    [VLCLibraryImageCache thumbnailForLibraryItem:entry.mediaItem
                                   withCompletion:^(const NSImage * const thumbnail) {
        typeof(self) const strongSelf = weakSelf;
        if (strongSelf == nil || thumbnail == nil ||
            ![strongSelf->_representedIdentifier isEqualToString:identifier]) {
            return;
        }
        strongSelf->_thumbnailLayerView.layer.contents = (NSImage *)thumbnail;
    }];

    _durationBadge.hidden = entry.durationMilliseconds <= 0;
    _durationBadge.label.stringValue = entry.durationString;

    const BOOL completed = entry.watchState == VLCLibraryVideoWatchStateCompleted;
    _completedBadge.hidden = !completed;
    _completedBadge.label.stringValue = _NS("✓ Watched");

    _progressLine.hidden = entry.watchState == VLCLibraryVideoWatchStateNotStarted;
    _progressLine.fraction = entry.watchedFraction;
    _progressLine.fillColor = completed ? NSColor.systemGreenColor : NSColor.systemRedColor;

    _titleLabel.stringValue = entry.fileName;
    _titleLabel.textColor = NSColor.labelColor;
    _detailLabel.stringValue = entry.progressString;

    NSMutableString * const toolTip = [NSMutableString stringWithString:
                                       entry.fileURL.isFileURL ? entry.fileURL.path : entry.fileName];
    if (entry.lastWatchedDate != nil) {
        [toolTip appendFormat:@"\n%@ %@", _NS("Last watched:"), entry.lastWatchedString];
    }
    self.view.toolTip = toolTip;
}

@end
