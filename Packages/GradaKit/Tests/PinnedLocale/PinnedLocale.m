#import <Foundation/Foundation.h>

/// Tests check English text with US number formats, but `swift test` takes the Mac's language and region. Foundation reads
/// them once, on first use, so this overrides them as the test bundle loads, before any Swift code runs. It lasts for
/// the process only, like the launch arguments `-AppleLanguages (en) -AppleLocale en_US`.
__attribute__((constructor)) static void pinLocale(void) {
    @autoreleasepool {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        NSMutableDictionary *arguments = [[defaults volatileDomainForName:NSArgumentDomain] mutableCopy];
        arguments[@"AppleLanguages"] = @[@"en"];
        arguments[@"AppleLocale"] = @"en_US";
        [defaults setVolatileDomain:arguments forName:NSArgumentDomain];
    }
}
