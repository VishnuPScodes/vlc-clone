/*****************************************************************************
 * VLCLibraryVideoFoldersTableCellViews.m: MacOS X interface module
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

#import "VLCLibraryVideoFoldersTableCellViews.h"

#import "extensions/NSImage+VLCAdditions.h"
#import "library/VLCLibraryDataTypes.h"
#import "library/VLCLibraryImageCache.h"
#import "library/video-folders-library/VLCLibraryVideoFoldersEntry.h"

static NSTextField *VLCVideoFoldersMakeLabel(NSFont *font, NSColor *color)
{
    NSTextField * const label = [NSTextField labelWithString:@""];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = font;
    label.textColor = color;
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    label.maximumNumberOfLines = 1;
    label.allowsExpansionToolTips = YES;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    return label;
}

static NSColor *VLCVideoFoldersAccentColor(void)
{
    if (@available(macOS 10.14, *)) {
        return NSColor.controlAccentColor;
    }
    return NSColor.systemBlueColor;
}

// MARK: - Thumbnail

@interface VLCLibraryVideoFoldersThumbnailCellView ()
{
    NSImageView *_thumbnailView;
    int64_t _representedLibraryID;
}
@end

@implementation VLCLibraryVideoFoldersThumbnailCellView

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        _thumbnailView = [[NSImageView alloc] init];
        _thumbnailView.translatesAutoresizingMaskIntoConstraints = NO;
        _thumbnailView.imageScaling = NSImageScaleProportionallyUpOrDown;
        _thumbnailView.wantsLayer = YES;
        _thumbnailView.layer.cornerRadius = 4.;
        _thumbnailView.layer.masksToBounds = YES;
        _thumbnailView.layer.backgroundColor = NSColor.blackColor.CGColor;
        [self addSubview:_thumbnailView];
        self.imageView = _thumbnailView;
        [NSLayoutConstraint activateConstraints:@[
            [_thumbnailView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_thumbnailView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4.],
            [_thumbnailView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4.],
            [_thumbnailView.heightAnchor constraintEqualToAnchor:_thumbnailView.widthAnchor multiplier:9. / 16.],
        ]];
    }
    return self;
}

- (void)configureWithEntry:(VLCLibraryVideoFoldersEntry *)entry
{
    _representedLibraryID = entry.libraryID;
    _thumbnailView.image = NSImage.VLCPlaceholderVideoImage;

    const int64_t libraryID = entry.libraryID;
    __weak typeof(self) weakSelf = self;
    [VLCLibraryImageCache thumbnailForLibraryItem:entry.mediaItem
                                   withCompletion:^(const NSImage * const thumbnail) {
        typeof(self) const strongSelf = weakSelf;
        if (strongSelf == nil || thumbnail == nil || strongSelf->_representedLibraryID != libraryID) {
            return;
        }
        strongSelf->_thumbnailView.image = (NSImage *)thumbnail;
    }];
}

@end

// MARK: - Name

@interface VLCLibraryVideoFoldersNameCellView ()
{
    NSTextField *_nameLabel;
    NSTextField *_folderLabel;
}
@end

@implementation VLCLibraryVideoFoldersNameCellView

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        _nameLabel = VLCVideoFoldersMakeLabel([NSFont systemFontOfSize:NSFont.systemFontSize
                                                                 weight:NSFontWeightMedium],
                                              NSColor.labelColor);
        _folderLabel = VLCVideoFoldersMakeLabel([NSFont systemFontOfSize:NSFont.smallSystemFontSize],
                                                NSColor.secondaryLabelColor);
        _folderLabel.lineBreakMode = NSLineBreakByTruncatingHead;
        [self addSubview:_nameLabel];
        [self addSubview:_folderLabel];
        self.textField = _nameLabel;
        [NSLayoutConstraint activateConstraints:@[
            [_nameLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4.],
            [_nameLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-4.],
            [_nameLabel.bottomAnchor constraintEqualToAnchor:self.centerYAnchor constant:1.],
            [_folderLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
            [_folderLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-4.],
            [_folderLabel.topAnchor constraintEqualToAnchor:self.centerYAnchor constant:3.],
        ]];
    }
    return self;
}

- (void)configureWithEntry:(VLCLibraryVideoFoldersEntry *)entry
{
    _nameLabel.stringValue = entry.fileName;
    _folderLabel.stringValue = entry.folderPath;
    self.toolTip = entry.fileURL.isFileURL ? entry.fileURL.path : entry.fileName;
}

@end

// MARK: - Text

@interface VLCLibraryVideoFoldersTextCellView ()
{
    NSTextField *_label;
}
@end

@implementation VLCLibraryVideoFoldersTextCellView

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        _label = VLCVideoFoldersMakeLabel([NSFont monospacedDigitSystemFontOfSize:NSFont.systemFontSize
                                                                           weight:NSFontWeightRegular],
                                          NSColor.labelColor);
        _label.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_label];
        self.textField = _label;
        [NSLayoutConstraint activateConstraints:@[
            [_label.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4.],
            [_label.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-4.],
            [_label.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        ]];
    }
    return self;
}

- (void)configureWithString:(NSString *)string secondary:(BOOL)secondary
{
    _label.stringValue = string;
    _label.textColor = secondary ? NSColor.secondaryLabelColor : NSColor.labelColor;
}

@end

// MARK: - Progress

@interface VLCLibraryVideoFoldersProgressBar : NSView
@property (nonatomic) double fraction;
@property (nonatomic, copy) NSColor *fillColor;
@end

@implementation VLCLibraryVideoFoldersProgressBar

- (BOOL)isFlipped
{
    return YES;
}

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
    const CGFloat radius = NSHeight(bounds) / 2.;
    [[NSColor.tertiaryLabelColor colorWithAlphaComponent:.25] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:bounds xRadius:radius yRadius:radius] fill];

    if (self.fraction <= 0.) {
        return;
    }
    NSRect fillRect = bounds;
    fillRect.size.width = MAX(NSHeight(bounds), NSWidth(bounds) * self.fraction);
    [(self.fillColor ?: VLCVideoFoldersAccentColor()) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:fillRect xRadius:radius yRadius:radius] fill];
}

@end

@interface VLCLibraryVideoFoldersProgressCellView ()
{
    VLCLibraryVideoFoldersProgressBar *_progressBar;
    NSTextField *_progressLabel;
}
@end

@implementation VLCLibraryVideoFoldersProgressCellView

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        _progressBar = [[VLCLibraryVideoFoldersProgressBar alloc] init];
        _progressBar.translatesAutoresizingMaskIntoConstraints = NO;
        _progressLabel = VLCVideoFoldersMakeLabel([NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize
                                                                                    weight:NSFontWeightRegular],
                                                  NSColor.secondaryLabelColor);
        _progressLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_progressBar];
        [self addSubview:_progressLabel];
        self.textField = _progressLabel;
        [NSLayoutConstraint activateConstraints:@[
            [_progressBar.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4.],
            [_progressBar.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8.],
            [_progressBar.heightAnchor constraintEqualToConstant:6.],
            [_progressBar.bottomAnchor constraintEqualToAnchor:self.centerYAnchor constant:-2.],
            [_progressLabel.leadingAnchor constraintEqualToAnchor:_progressBar.leadingAnchor],
            [_progressLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-4.],
            [_progressLabel.topAnchor constraintEqualToAnchor:self.centerYAnchor constant:2.],
        ]];
    }
    return self;
}

- (void)configureWithEntry:(VLCLibraryVideoFoldersEntry *)entry
{
    _progressBar.fraction = entry.watchedFraction;
    _progressBar.fillColor = entry.watchState == VLCLibraryVideoWatchStateCompleted
        ? NSColor.systemGreenColor
        : VLCVideoFoldersAccentColor();
    _progressLabel.stringValue = entry.progressString;
    _progressLabel.textColor = entry.watchState == VLCLibraryVideoWatchStateNotStarted
        ? NSColor.tertiaryLabelColor
        : NSColor.secondaryLabelColor;
}

@end
