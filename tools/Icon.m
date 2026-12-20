#import <AppKit/AppKit.h>
int main(void) {
    @autoreleasepool {
        NSImage *logo = [[NSImage alloc] initWithContentsOfFile:@"assets/detector.png"];
        if (!logo.isValid)
            return 1;
        for (int size = 16; size <= 512; size *= 2) {
            if (size == 64)
                continue;
            for (int scale = 1; scale <= 2; scale++) {
                int n = size * scale;
                NSBitmapImageRep *bitmap =
                    [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                            pixelsWide:n
                                                            pixelsHigh:n
                                                         bitsPerSample:8
                                                       samplesPerPixel:4
                                                              hasAlpha:YES
                                                              isPlanar:NO
                                                        colorSpaceName:NSDeviceRGBColorSpace
                                                           bytesPerRow:0
                                                          bitsPerPixel:0];
                [NSGraphicsContext saveGraphicsState];
                NSGraphicsContext.currentContext =
                    [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
                NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
                [logo drawInRect:NSMakeRect(0, 0, n, n)
                        fromRect:NSZeroRect
                       operation:NSCompositingOperationSourceOver
                        fraction:1];
                [NSGraphicsContext restoreGraphicsState];
                NSString *name = [NSString stringWithFormat:@"build/Icon.iconset/icon_%dx%d%@.png", size,
                                                            size, scale == 2 ? @"@2x" : @""];
                if (![[bitmap representationUsingType:NSBitmapImageFileTypePNG
                                           properties:@{}] writeToFile:name atomically:YES])
                    return 1;
            }
        }
        return 0;
    }
}
