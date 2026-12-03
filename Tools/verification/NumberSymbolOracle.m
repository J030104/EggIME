#import <Foundation/Foundation.h>
@protocol SystemZhuyin
-(id)initWithDelegate:(id)delegate;
-(BOOL)addNonZhuyinInput:(NSString *)text;
-(id)aggregateCandidatesForPunctuationAtRange:(NSRange)range;
-(id)inputBuffer;
-(void)confirmCandidate:(id)candidate;
@end
@protocol Surface
-(id)surface;
@end
static id<SystemZhuyin> freshEngine(void) {return [[NSClassFromString(@"CIMMecabraZhuyinEngine") alloc] initWithDelegate:nil];}
static NSArray *surfaces(id<SystemZhuyin> engine, NSRange range) {
 NSMutableArray *out=[NSMutableArray array];
 for(id<Surface> candidate in [engine aggregateCandidatesForPunctuationAtRange:range]) [out addObject:[candidate surface] ?: [NSNull null]];
 return out;
}
static NSRange inputRange(id<SystemZhuyin> engine) {return NSMakeRange(0,[[engine inputBuffer] length]);}
static NSDictionary *probe(NSString *input) {
 id<SystemZhuyin> engine=freshEngine();BOOL success=[engine addNonZhuyinInput:input];NSString *buffer=[[engine inputBuffer] copy] ?: @"";
 return @{@"input":input,@"success":@(success),@"buffer":buffer,@"candidates":buffer.length ? surfaces(engine,inputRange(engine)) : @[]};
}
int main() { @autoreleasepool {
 if (![[NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/CoreChineseEngine.framework"] load]) return 2;
 NSArray *inputs=@[@"!",@"@",@"#",@"$",@"%",@"^",@"&",@"*",@"(",@")",@"-",@"_",@"=",@"+"];
 NSMutableArray *rows=[NSMutableArray array];
 NSMutableArray *replacementRows=[NSMutableArray array];
 for (NSString *input in inputs) {
  [rows addObject:probe(input)];
  id<SystemZhuyin> initial=freshEngine();[initial addNonZhuyinInput:input];
  NSArray *initialCandidates=[initial aggregateCandidatesForPunctuationAtRange:inputRange(initial)];
  for(NSUInteger idx=0;idx<initialCandidates.count;idx++) {
   id<SystemZhuyin> e=freshEngine();[e addNonZhuyinInput:input];
   NSArray *cs=[e aggregateCandidatesForPunctuationAtRange:inputRange(e)];id<Surface> chosen=cs[idx];NSString *surface=[[chosen surface] copy];[e confirmCandidate:chosen];
   [replacementRows addObject:@{@"input":input,@"choice":surface,@"inputBuffer":[[e inputBuffer] copy] ?: @"",@"candidatesAfterConfirmation":surfaces(e,inputRange(e)),@"queriedRange":@{@"location":@(0),@"length":@([[e inputBuffer] length])},@"candidatesAtLastCharacterAfterConfirmation":surfaces(e,NSMakeRange([[e inputBuffer] length]-1,1))}];
  }
 }
 NSMutableArray *digitRows=[NSMutableArray array];for(NSString *digit in @[@"0",@"1",@"2",@"3",@"4",@"5",@"6",@"7",@"8",@"9"]) [digitRows addObject:probe(digit)];
 NSOperatingSystemVersion os=NSProcessInfo.processInfo.operatingSystemVersion;
 NSDictionary *result=@{@"source":@"CoreChineseEngine CIMMecabraZhuyinEngine",@"macOS":NSProcessInfo.processInfo.operatingSystemVersionString,@"macOSVersion":@{@"major":@(os.majorVersion),@"minor":@(os.minorVersion),@"patch":@(os.patchVersion)},@"directInput":rows,@"confirmedChoices":replacementRows,@"digitsNonZhuyinInputOnly":digitRows,@"limitations":@[@"Direct non-phonetic engine input; not a physical TCIM UI keyboard replay.",@"Digit rows explicitly call addNonZhuyinInput and do not establish normal phonetic number-key routing.",@"Fresh default engine for each root input, no user input-source or preference changes."]};
 NSData *json=[NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingPrettyPrinted error:nil];if(!json)return 3;fwrite(json.bytes,1,json.length,stdout);printf("\n");
}}
