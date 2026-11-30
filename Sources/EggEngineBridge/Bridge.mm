#import <Foundation/Foundation.h>

#include "EggEngineBridge.h"
#include "McBopomofoLM.h"
#include "gramambular2/reading_grid.h"

#include <algorithm>
#include <climits>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace {
using Grid = Formosa::Gramambular2::ReadingGrid;

#if __has_feature(objc_arc)
#define HE_AUTORELEASE(value) (value)
#else
#define HE_AUTORELEASE(value) [(value) autorelease]
#endif

NSString *String(const std::string &value) {
    NSString *result = HE_AUTORELEASE([[NSString alloc] initWithBytes:value.data()
                                               length:value.size()
                                             encoding:NSUTF8StringEncoding]);
    return result ?: @"";
}

std::string UTF8(NSString *value) {
    const char *bytes = value.UTF8String;
    return bytes ? std::string(bytes) : std::string();
}

char *JSON(id value) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:value options:0 error:nullptr];
    if (!data) return nullptr;
    char *result = static_cast<char *>(std::malloc(data.length + 1));
    if (!result) return nullptr;
    std::memcpy(result, data.bytes, data.length);
    result[data.length] = '\0';
    return result;
}

id DecodeJSON(const char *input) {
    if (!input) return nil;
    NSData *data = [[NSString stringWithUTF8String:input] dataUsingEncoding:NSUTF8StringEncoding];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nullptr] : nil;
}

std::vector<std::string> ReadingsFromJSON(id value) {
    std::vector<std::string> result;
    if (![value isKindOfClass:[NSArray class]]) return result;
    for (id item in value) {
        if (![item isKindOfClass:[NSString class]]) return {};
        result.push_back(UTF8(item));
    }
    return result;
}

class LanguageModel final : public McBopomofo::McBopomofoLM {
public:
    std::vector<Formosa::Gramambular2::LanguageModel::Unigram> getUnigrams(const std::string &key) override {
        auto result = McBopomofo::McBopomofoLM::getUnigrams(key);
        std::set<std::string> excluded;
        for (const auto &entry : excludedPhrases_.getUnigrams(key)) excluded.insert(entry.value());
        // Upstream intentionally hides unsupported macros. EggIME preserves the token
        // and records a diagnostic so a new dictionary token is never silently lost.
        for (const auto &entry : languageModel_.getUnigrams(key)) {
            const auto &value = entry.value();
            if (value.rfind("MACRO@", 0) != 0 || excluded.count(value) || convertMacro(value) != value) continue;
            if (std::none_of(result.begin(), result.end(), [&](const auto &item) { return item.value() == value; }))
                result.emplace_back(value, entry.score(), value);
        }
        return result;
    }

    std::vector<std::string> readingsForValue(const std::string &value) const {
        std::vector<std::string> result;
        for (const auto &found : languageModel_.getReadings(value)) {
            if (std::find(result.begin(), result.end(), found.reading) == result.end()) {
                result.push_back(found.reading);
            }
        }
        return result;
    }
};

using PreferenceBoosts = std::map<std::string, std::map<std::string, double>>;

// Preferences adjust the public model's score without modifying its dictionaries
// or confusing learned defaults with the grid's explicit manual overrides.
class PreferenceLanguageModel final : public Formosa::Gramambular2::LanguageModel {
public:
    explicit PreferenceLanguageModel(std::shared_ptr<LanguageModel> base) : base_(std::move(base)) {}

    std::vector<Unigram> getUnigrams(const std::string &reading) override {
        auto unigrams = base_->getUnigrams(reading);
        auto preferences = boosts_.find(reading);
        if (preferences == boosts_.end()) return unigrams;
        std::vector<Unigram> result;
        result.reserve(unigrams.size());
        for (const auto &unigram : unigrams) {
            auto found = preferences->second.find(unigram.value());
            double score = unigram.score();
            if (found != preferences->second.end() && std::isfinite(score + found->second))
                score += found->second;
            result.emplace_back(unigram.value(), score, unigram.rawValue());
        }
        return result;
    }

    bool hasUnigrams(const std::string &reading) override { return base_->hasUnigrams(reading); }
    void setBoosts(PreferenceBoosts boosts) { boosts_ = std::move(boosts); }

private:
    std::shared_ptr<LanguageModel> base_;
    PreferenceBoosts boosts_;
};

NSString *FormattedDate(NSDate *date, NSString *format,
                        NSString *calendarID = NSCalendarIdentifierGregorian,
                        NSString *localeID = @"zh_TW") {
    NSDateFormatter *formatter = HE_AUTORELEASE([NSDateFormatter new]);
    formatter.locale = HE_AUTORELEASE([[NSLocale alloc] initWithLocaleIdentifier:localeID]);
    formatter.calendar = HE_AUTORELEASE([[NSCalendar alloc] initWithCalendarIdentifier:calendarID]);
    formatter.timeZone = [NSTimeZone localTimeZone];
    formatter.dateFormat = format;
    return [formatter stringFromDate:date];
}

bool IsReading(NSString *text) {
    if (text.length == 0) return false;
    for (NSUInteger index = 0; index < text.length; ++index) {
        unichar c = [text characterAtIndex:index];
        if ((c >= 0x3105 && c <= 0x312f) || c == '-' || c == 0x02ca || c == 0x02c7 ||
            c == 0x02cb || c == 0x02d9) continue;
        return false;
    }
    return true;
}
}  // namespace

struct HEChineseEngine {
    std::shared_ptr<LanguageModel> model = std::make_shared<LanguageModel>();
    std::shared_ptr<PreferenceLanguageModel> preferredModel = std::make_shared<PreferenceLanguageModel>(model);
    Grid grid{preferredModel};
    std::string userPath;
    std::string excludedPath;
    // Upstream user dictionaries keep string_views into these owned buffers.
    std::string userData;
    std::string excludedData;
    std::vector<Grid::Candidate> lastCandidates;
    std::map<const Grid::Node *, std::pair<std::weak_ptr<Grid::Node>, std::string>> manualPins;
    std::vector<std::string> vocabularyDiagnostics;
    std::set<std::string> unknownMacros;

    std::string expandMacro(const std::string &input) {
        if (input.rfind("MACRO@", 0) != 0) return input;
        NSString *token = String(input.substr(6));
        NSDate *now = [NSDate date];
        NSCalendar *calendar = HE_AUTORELEASE([[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian]);
        calendar.timeZone = [NSTimeZone localTimeZone];
        if ([token hasPrefix:@"DATE_"]) {
            NSInteger offset = [token containsString:@"TOMORROW"] ? 1 :
                               ([token containsString:@"YESTERDAY"] ? -1 : 0);
            if ([token containsString:@"TODAY"] || [token containsString:@"TOMORROW"] ||
                [token containsString:@"YESTERDAY"]) {
                NSDate *date = [calendar dateByAddingUnit:NSCalendarUnitDay value:offset toDate:now options:0];
                if ([token hasSuffix:@"MEDIUM_ROC"]) {
                    NSDateComponents *parts = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:date];
                    return UTF8([NSString stringWithFormat:@"民國%ld年%ld月%ld日", (long)parts.year - 1911,
                                 (long)parts.month, (long)parts.day]);
                }
                if ([token hasSuffix:@"MEDIUM_CHINESE"])
                    return UTF8(FormattedDate(date, @"U年MMMMd日", NSCalendarIdentifierChinese));
                if ([token hasSuffix:@"MEDIUM_JAPANESE"])
                    return UTF8(FormattedDate(date, @"Gy年M月d日", NSCalendarIdentifierJapanese, @"ja_JP"));
                if ([token hasSuffix:@"WEEKDAY_JAPANESE"])
                    return UTF8(FormattedDate(date, @"EEEE", NSCalendarIdentifierGregorian, @"ja_JP"));
                if ([token hasSuffix:@"WEEKDAY_SHORT"]) return UTF8(FormattedDate(date, @"EEE"));
                if ([token hasSuffix:@"2_WEEKDAY"]) {
                    NSString *weekday = FormattedDate(date, @"EEEE");
                    return UTF8([weekday stringByReplacingOccurrencesOfString:@"星期" withString:@"禮拜"]);
                }
                if ([token hasSuffix:@"WEEKDAY"]) return UTF8(FormattedDate(date, @"EEEE"));
                if ([token hasSuffix:@"SHORT"])
                    return UTF8(FormattedDate(date, @"yyyy-MM-dd", NSCalendarIdentifierGregorian, @"en_US_POSIX"));
                if ([token hasSuffix:@"MEDIUM"]) return UTF8(FormattedDate(date, @"yyyy年M月d日"));
            }
        }
        if ([token hasPrefix:@"THIS_YEAR_"] || [token hasPrefix:@"NEXT_YEAR_"] ||
            [token hasPrefix:@"LAST_YEAR_"]) {
            NSInteger offset = [token hasPrefix:@"NEXT"] ? 1 : ([token hasPrefix:@"LAST"] ? -1 : 0);
            NSDate *date = [calendar dateByAddingUnit:NSCalendarUnitYear value:offset toDate:now options:0];
            NSInteger year = [calendar component:NSCalendarUnitYear fromDate:date];
            if ([token hasSuffix:@"PLAIN_WITH_ERA"])
                return UTF8([NSString stringWithFormat:@"西元%ld年", (long)year]);
            if ([token hasSuffix:@"PLAIN"])
                return UTF8([NSString stringWithFormat:@"%ld年", (long)year]);
            if ([token hasSuffix:@"ROC"])
                return UTF8([NSString stringWithFormat:@"民國%ld年", (long)year - 1911]);
            if ([token hasSuffix:@"JAPANESE"])
                return UTF8(FormattedDate(date, @"Gy年", NSCalendarIdentifierJapanese, @"ja_JP"));
            NSArray<NSString *> *stems = @[@"甲", @"乙", @"丙", @"丁", @"戊", @"己", @"庚", @"辛", @"壬", @"癸"];
            NSArray<NSString *> *branches = @[@"子", @"丑", @"寅", @"卯", @"辰", @"巳", @"午", @"未", @"申", @"酉", @"戌", @"亥"];
            NSArray<NSString *> *animals = @[@"鼠", @"牛", @"虎", @"兔", @"龍", @"蛇", @"馬", @"羊", @"猴", @"雞", @"狗", @"豬"];
            NSInteger cycle = (year - 4) % 60;
            if (cycle < 0) cycle += 60;
            if ([token hasSuffix:@"GANZHI"])
                return UTF8([NSString stringWithFormat:@"%@%@年", stems[cycle % 10], branches[cycle % 12]]);
            if ([token hasSuffix:@"CHINESE_ZODIAC"])
                return UTF8([animals[cycle % 12] stringByAppendingString:@"年"]);
        }
        if ([token isEqualToString:@"TIME_NOW_SHORT"]) return UTF8(FormattedDate(now, @"HH:mm"));
        if ([token isEqualToString:@"TIME_NOW_MEDIUM"]) return UTF8(FormattedDate(now, @"HH:mm:ss"));
        if ([token isEqualToString:@"TIMEZONE_STANDARD"]) return UTF8([NSTimeZone localTimeZone].name);
        if ([token isEqualToString:@"TIMEZONE_GENERIC_SHORT"])
            return UTF8([[NSTimeZone localTimeZone] abbreviationForDate:now] ?: [NSTimeZone localTimeZone].name);
        if (unknownMacros.insert(input).second) {
            NSLog(@"EggIME: dictionary macro not expanded: %@", String(input));
        }
        return input;
    }

    std::string inferredReading(NSString *text) {
        std::string direct = model->getReading(UTF8(text));
        if (!direct.empty() && IsReading(String(direct))) return direct;
        __block NSMutableArray<NSString *> *parts = [NSMutableArray array];
        __block bool failed = false;
        [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                                options:NSStringEnumerationByComposedCharacterSequences
                             usingBlock:^(NSString *part, NSRange, NSRange, BOOL *stop) {
            std::string reading = model->getReading(UTF8(part));
            if (reading.empty() || !IsReading(String(reading))) { failed = true; *stop = YES; }
            else [parts addObject:String(reading)];
        }];
        return failed ? std::string() : UTF8([parts componentsJoinedByString:@"-"]);
    }

    std::string vocabularyData(const std::string &path, bool excluded) {
        if (path.empty()) return {};
        NSError *error = nil;
        NSString *contents = [NSString stringWithContentsOfFile:String(path) encoding:NSUTF8StringEncoding error:&error];
        if (!contents) {
            if (error.code != NSFileReadNoSuchFileError)
                vocabularyDiagnostics.push_back(excluded ? "Unable to read excluded vocabulary." : "Unable to read user vocabulary.");
            return {};
        }
        NSMutableArray<NSString *> *rows = [NSMutableArray array];
        NSArray<NSString *> *lines = [contents componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
        for (NSUInteger number = 0; number < lines.count; ++number) {
            NSString *line = [lines[number] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (line.length == 0 || [line hasPrefix:@"#"]) continue;
            NSRange space = [line rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet] options:NSBackwardsSearch];
            if (space.location != NSNotFound) {
                NSString *reading = [[line substringFromIndex:space.location + 1]
                                     stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                if (IsReading(reading)) { [rows addObject:line]; continue; }
            }
            std::vector<std::string> readings = excluded ? model->readingsForValue(UTF8(line)) : std::vector<std::string>{};
            readings.erase(std::remove_if(readings.begin(), readings.end(), [](const auto &reading) {
                return !IsReading(String(reading));
            }), readings.end());
            if (readings.empty()) {
                std::string inferred = inferredReading(line);
                if (!inferred.empty()) readings.push_back(std::move(inferred));
            }
            if (readings.empty()) {
                vocabularyDiagnostics.push_back(std::string(excluded ? "Excluded" : "User") +
                    " vocabulary line " + std::to_string(number + 1) + " has no inferable Bopomofo reading.");
                continue;
            }
            for (const auto &reading : readings)
                [rows addObject:[NSString stringWithFormat:@"%@ %@", line, String(reading)]];
        }
        return UTF8([[rows componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"]);
    }

    void reloadVocabulary() {
        vocabularyDiagnostics.clear();
        std::string nextUser = vocabularyData(userPath, false);
        std::string nextExcluded = vocabularyData(excludedPath, true);
        model->loadUserPhrases(nullptr, size_t{0});
        model->loadExcludedPhrases(nullptr, 0);
        userData = std::move(nextUser);
        excludedData = std::move(nextExcluded);
        if (!userData.empty()) model->loadUserPhrases(userData.data(), userData.size());
        if (!excludedData.empty()) model->loadExcludedPhrases(excludedData.data(), excludedData.size());
        lastCandidates.clear();
    }

    bool applyPin(size_t start, const std::string &text) {
        if (start >= grid.length()) return false;
        const auto &span = grid.spans()[start];
        for (size_t length = 1; length <= span.maxLength(); ++length) {
            const auto &node = span.nodeOf(length);
            if (!node) continue;
            for (const auto &unigram : node->unigrams()) {
                if (unigram.value() == text) {
                    bool applied = grid.overrideCandidate(start, Grid::Candidate(node->reading(), text));
                    if (applied) manualPins[node.get()] = {node, text};
                    return applied;
                }
            }
        }
        return false;
    }

    std::map<size_t, std::string> pins() {
        std::map<size_t, std::string> result;
        size_t start = 0;
        for (const auto &node : grid.walk().nodes) {
            if (isManualPin(node)) result[start] = node->value();
            start += node->spanningLength();
        }
        return result;
    }

    bool isManualPin(const Grid::NodePtr &node) const {
        auto found = manualPins.find(node.get());
        return found != manualPins.end() && found->second.first.lock() == node &&
            node->isOverridden() && node->value() == found->second.second;
    }

    void updateSelectedPin(const Grid::Candidate &candidate, bool pinned) {
        size_t location = grid.cursor() == grid.length() && grid.length() ? grid.length() - 1 : grid.cursor();
        for (size_t start = 0; start < grid.spans().size(); ++start) {
            const auto &span = grid.spans()[start];
            for (size_t length = 1; length <= span.maxLength(); ++length) {
                const auto &node = span.nodeOf(length);
                if (!node || start > location || start + length <= location ||
                    node->reading() != candidate.reading || node->value() != candidate.value) continue;
                if (pinned) manualPins[node.get()] = {node, node->value()};
                else manualPins.erase(node.get());
            }
        }
    }

    bool restore(const std::vector<std::string> &readings,
                 const std::map<size_t, std::string> &pinned, size_t cursor) {
        for (const auto &reading : readings) if (!model->hasUnigrams(reading)) return false;
        grid.clear();
        lastCandidates.clear();
        manualPins.clear();
        for (const auto &reading : readings) grid.insertReading(reading);
        for (const auto &[start, text] : pinned) applyPin(start, text);
        grid.setCursor(std::min(cursor, grid.length()));
        return true;
    }
};

extern "C" HEChineseEngine *HEEngineCreate(const char *data_path, const char *user_path,
                                           const char *excluded_path) {
    @autoreleasepool {
        try {
            auto engine = std::make_unique<HEChineseEngine>();
            engine->userPath = user_path ? user_path : "";
            engine->excludedPath = excluded_path ? excluded_path : "";
            engine->model->loadLanguageModel(data_path);
            HEChineseEngine *raw = engine.get();
            engine->model->setMacroConverter([raw](const auto &token) { return raw->expandMacro(token); });
            if (data_path) {
                NSString *associated = [[String(data_path) stringByDeletingLastPathComponent]
                                        stringByAppendingPathComponent:@"associated-phrases-v2.txt"];
                engine->model->loadAssociatedPhrasesV2(associated.fileSystemRepresentation);
            }
            engine->reloadVocabulary();
            return engine.release();
        } catch (...) { return nullptr; }
    }
}

extern "C" void HEEngineDestroy(HEChineseEngine *engine) { delete engine; }
extern "C" int HEEngineIsReady(HEChineseEngine *engine) {
    return engine && engine->model->isDataModelLoaded();
}
extern "C" int HEEngineCanRead(HEChineseEngine *engine, const char *reading) {
    @autoreleasepool { return HEEngineIsReady(engine) && reading && engine->model->hasUnigrams(reading); }
}
extern "C" int HEEngineInsert(HEChineseEngine *engine, const char *reading) {
    @autoreleasepool {
        if (!HEEngineIsReady(engine) || !reading) return 0;
        engine->lastCandidates.clear();
        return engine->grid.insertReading(reading);
    }
}
extern "C" void HEEngineClear(HEChineseEngine *engine) {
    if (engine) { engine->grid.clear(); engine->lastCandidates.clear(); engine->manualPins.clear(); }
}
extern "C" void HEEngineMoveCursor(HEChineseEngine *engine, int position) {
    if (engine) {
        engine->grid.setCursor(std::min(static_cast<size_t>(std::max(position, 0)), engine->grid.length()));
        engine->lastCandidates.clear();
    }
}
extern "C" int HEEngineBackspace(HEChineseEngine *engine) {
    @autoreleasepool {
        if (!engine) return 0;
        engine->lastCandidates.clear();
        return engine->grid.deleteReadingBeforeCursor();
    }
}
extern "C" int HEEngineDeleteForward(HEChineseEngine *engine) {
    @autoreleasepool {
        if (!engine) return 0;
        engine->lastCandidates.clear();
        return engine->grid.deleteReadingAfterCursor();
    }
}
extern "C" int HEEngineSelectCandidate(HEChineseEngine *engine, int index, int pinned) {
    @autoreleasepool {
        if (!engine || index < 0) return 0;
        if (engine->lastCandidates.empty()) engine->lastCandidates = engine->grid.candidatesAt(engine->grid.cursor());
        if (static_cast<size_t>(index) >= engine->lastCandidates.size()) return 0;
        const auto &candidate = engine->lastCandidates[index];
        bool result = engine->grid.overrideCandidate(engine->grid.cursor(), candidate,
            pinned ? Grid::Node::OverrideType::kOverrideValueWithHighScore :
                     Grid::Node::OverrideType::kOverrideValueWithScoreFromTopUnigram);
        if (result) engine->updateSelectedPin(candidate, pinned != 0);
        engine->lastCandidates.clear();
        return result;
    }
}
extern "C" void HEEngineReloadVocabulary(HEChineseEngine *engine) {
    @autoreleasepool {
        if (!engine) return;
        auto readings = engine->grid.readings();
        auto pins = engine->pins();
        auto cursor = engine->grid.cursor();
        engine->reloadVocabulary();
        if (!engine->restore(readings, pins, cursor)) {
            engine->grid.clear();
            engine->vocabularyDiagnostics.push_back("Vocabulary reload removed a composing reading.");
        }
    }
}
extern "C" int HEEngineSetPreferenceBoostsJSON(HEChineseEngine *engine, const char *boosts_json) {
    @autoreleasepool {
        if (!engine) return 0;
        id decoded = DecodeJSON(boosts_json);
        if (![decoded isKindOfClass:[NSDictionary class]]) return 0;
        PreferenceBoosts boosts;
        for (id reading in decoded) {
            if (![reading isKindOfClass:[NSString class]] || [reading length] == 0 ||
                ![decoded[reading] isKindOfClass:[NSDictionary class]]) return 0;
            id entries = decoded[reading];
            for (id text in entries) {
                id value = entries[text];
                if (![text isKindOfClass:[NSString class]] || [text length] == 0 ||
                    ![value isKindOfClass:[NSNumber class]] ||
                    CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) return 0;
                double score = [value doubleValue];
                if (!std::isfinite(score)) return 0;
                boosts[UTF8(reading)][UTF8(text)] = score;
            }
        }
        auto readings = engine->grid.readings();
        auto pins = engine->pins();
        size_t cursor = engine->grid.cursor();
        engine->preferredModel->setBoosts(std::move(boosts));
        return engine->restore(readings, pins, cursor);
    }
}
extern "C" char *HEEngineCopyStateJSON(HEChineseEngine *engine) {
    @autoreleasepool {
        NSMutableArray *readings = [NSMutableArray array];
        NSMutableArray *nodes = [NSMutableArray array];
        NSMutableString *text = [NSMutableString string];
        if (engine) {
            for (const auto &reading : engine->grid.readings()) [readings addObject:String(reading)];
            for (const auto &node : engine->grid.walk().nodes) {
                NSString *value = String(node->value());
                [nodes addObject:@{@"text": value, @"reading": String(node->reading()),
                    @"span": @(node->spanningLength()), @"pinned": @(engine->isManualPin(node))}];
                [text appendString:value];
            }
        }
        return JSON(@{@"readings": readings, @"cursor": @(engine ? engine->grid.cursor() : 0),
                      @"nodes": nodes, @"text": text});
    }
}
extern "C" char *HEEngineCopyCandidatesJSON(HEChineseEngine *engine) {
    @autoreleasepool {
        NSMutableArray *result = [NSMutableArray array];
        if (engine) {
            engine->lastCandidates = engine->grid.candidatesAt(engine->grid.cursor());
            for (size_t index = 0; index < engine->lastCandidates.size(); ++index) {
                const auto &candidate = engine->lastCandidates[index];
                [result addObject:@{@"text": String(candidate.value), @"reading": String(candidate.reading), @"index": @(index)}];
            }
        }
        return JSON(result);
    }
}
extern "C" char *HEEngineCopyLookupJSON(HEChineseEngine *engine, const char *reading, int limit) {
    @autoreleasepool {
        NSMutableArray *result = [NSMutableArray array];
        if (HEEngineIsReady(engine) && reading && limit > 0) {
            auto unigrams = engine->preferredModel->getUnigrams(reading);
            std::stable_sort(unigrams.begin(), unigrams.end(), [](const auto &left, const auto &right) {
                return left.score() > right.score();
            });
            size_t count = std::min(unigrams.size(), static_cast<size_t>(limit));
            for (size_t index = 0; index < count; ++index) {
                [result addObject:@{@"text": String(unigrams[index].value()), @"reading": String(reading), @"index": @(index)}];
            }
        }
        return JSON(result);
    }
}
extern "C" char *HEEngineCopyAssociatedJSON(HEChineseEngine *engine, const char *prefix, const char *readings_json) {
    @autoreleasepool {
        NSMutableArray *result = [NSMutableArray array];
        if (HEEngineIsReady(engine) && prefix) {
            auto readings = ReadingsFromJSON(DecodeJSON(readings_json));
            std::set<std::string> inserted;
            for (const auto &phrase : engine->model->findAssociatedPhrasesV2(prefix, readings)) {
                if (inserted.insert(phrase.value).second) [result addObject:String(phrase.value)];
            }
        }
        return JSON(result);
    }
}
extern "C" char *HEEngineCopyDiagnosticsJSON(HEChineseEngine *engine) {
    @autoreleasepool {
        NSMutableArray *result = [NSMutableArray array];
        if (engine) {
            for (const auto &message : engine->vocabularyDiagnostics) [result addObject:String(message)];
            for (const auto &token : engine->unknownMacros)
                [result addObject:[@"Unexpanded dictionary macro: " stringByAppendingString:String(token)]];
        }
        return JSON(result);
    }
}
extern "C" int HEEngineRestoreJSON(HEChineseEngine *engine, const char *state_json) {
    @autoreleasepool {
        if (!HEEngineIsReady(engine)) return 0;
        id value = DecodeJSON(state_json);
        if (![value isKindOfClass:[NSDictionary class]] || ![value[@"readings"] isKindOfClass:[NSArray class]]) return 0;
        auto readings = ReadingsFromJSON(value[@"readings"]);
        if (readings.size() != [value[@"readings"] count]) return 0;
        std::map<size_t, std::string> pinned;
        id rawPins = value[@"pinned"];
        if ([rawPins isKindOfClass:[NSDictionary class]]) {
            for (id key in rawPins) {
                if (![key isKindOfClass:[NSString class]] || ![rawPins[key] isKindOfClass:[NSString class]]) continue;
                NSInteger index = [key integerValue];
                if (index >= 0) pinned[static_cast<size_t>(index)] = UTF8(rawPins[key]);
            }
        }
        NSInteger cursor = [value[@"cursor"] respondsToSelector:@selector(integerValue)] ? [value[@"cursor"] integerValue] : 0;
        return engine->restore(readings, pinned, static_cast<size_t>(std::max<NSInteger>(0, cursor)));
    }
}
extern "C" void HEEngineFreeString(char *string) { std::free(string); }
