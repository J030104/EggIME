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
static NSArray *surfaces(id<SystemZhuyin> engine, NSRange range) {NSMutableArray *out=[NSMutableArray array];for(id<Surface> candidate in [engine aggregateCandidatesForPunctuationAtRange:range]) [out addObject:[candidate surface] ?: [NSNull null]];return out;}
int main() { @autoreleasepool {
 [[NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/CoreChineseEngine.framework"] load];
 NSMutableArray *rows=[NSMutableArray array];
 for (NSString *symbol in @[@"{",@"}",@"|",@":",@"\"",@"『",@"』",@"｜",@"：",@"“",@"”",@"「",@"【",@"｛",@"｝",@"＼",@"〃",@"々"]) {
 id<SystemZhuyin> engine = [[NSClassFromString(@"CIMMecabraZhuyinEngine") alloc] initWithDelegate:nil];
 BOOL success=[engine addNonZhuyinInput:symbol];
 NSArray *candidates=surfaces(engine,NSMakeRange(0,1));
 [rows addObject:@{@"input":symbol,@"success":@(success),@"buffer":[engine inputBuffer],@"candidates":candidates}];
 }
 id<SystemZhuyin> quotes=[[NSClassFromString(@"CIMMecabraZhuyinEngine") alloc] initWithDelegate:nil];
 NSMutableArray *sequence=[NSMutableArray array];
 for(int i=0;i<4;i++){[quotes addNonZhuyinInput:@"\""];NSString *b=[quotes inputBuffer];[sequence addObject:@{@"step":@(i+1),@"buffer":[b copy],@"candidates":surfaces(quotes,NSMakeRange(b.length-1,1))}];}
 NSMutableArray *replacementRows=[NSMutableArray array];
 for(NSString *input in @[@"{",@"}",@"|",@":",@"\""]){
 id<SystemZhuyin> initial=[[NSClassFromString(@"CIMMecabraZhuyinEngine") alloc] initWithDelegate:nil];[initial addNonZhuyinInput:input];NSArray *initialCandidates=[initial aggregateCandidatesForPunctuationAtRange:NSMakeRange(0,1)];
 for(NSUInteger idx=0;idx<initialCandidates.count;idx++){
 id<SystemZhuyin> e=[[NSClassFromString(@"CIMMecabraZhuyinEngine") alloc] initWithDelegate:nil];[e addNonZhuyinInput:input];NSArray *cs=[e aggregateCandidatesForPunctuationAtRange:NSMakeRange(0,1)];id<Surface> chosen=cs[idx];NSString *surface=[chosen surface];[e confirmCandidate:chosen];
 [replacementRows addObject:@{@"input":input,@"choice":surface,@"inputBuffer":[e inputBuffer],@"candidatesAfterConfirmation":surfaces(e,NSMakeRange(0,1))}];
 }
 }
 NSDictionary *result=@{@"source":@"CoreChineseEngine CIMMecabraZhuyinEngine",@"macOS":[NSProcessInfo processInfo].operatingSystemVersionString,@"directInput":rows,@"consecutiveQuotes":sequence,@"confirmedChoices":replacementRows};
 NSData *json=[NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingPrettyPrinted error:nil];fwrite(json.bytes,1,json.length,stdout);printf("\n");
}}
