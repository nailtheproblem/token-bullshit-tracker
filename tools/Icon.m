#import "../src/Style.h"
int main(void) {
    @autoreleasepool {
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
                CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
                CGContextTranslateCTM(ctx, 0, n);
                CGContextScaleCTM(ctx, 1, -1);
                badge(NSMakeRect(n * .092, n * .092, n * .816, n * .816));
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
