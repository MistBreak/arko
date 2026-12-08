// Copyright 2026 MistBreak.
// Pure Foundation / C++20 CDP AXTree Transformer, Incremental AX Delta Cache,
// BoxModel Geometry Parser & Structured Network JSON/GraphQL Ring-Buffer.
// Zero `libcef` link symbol dependency so `swift test` runs deterministically.

#import <Foundation/Foundation.h>
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#include "arko_cef_bridge.h"
#include "arko_cef_internal.h"

namespace arko_cef_util {

char* DuplicateCString(const std::string& src) {
  char* buf = static_cast<char*>(std::malloc(src.size() + 1));
  if (!buf) return nullptr;
  std::memcpy(buf, src.data(), src.size());
  buf[src.size()] = '\0';
  return buf;
}

}  // namespace arko_cef_util

namespace {

using arko_cef_util::DuplicateCString;

bool ContainsCaseInsensitiveToken(NSString* haystack) {
  if (!haystack || haystack.length == 0) return false;
  static NSRegularExpression* s_sensitive_re = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    s_sensitive_re = [NSRegularExpression
        regularExpressionWithPattern:
            @"(password|passwd|passcode|cvv|cvc|cc-number|card[-_]?number|ssn|totp|otp)"
                             options:NSRegularExpressionCaseInsensitive
                               error:nil];
  });
  NSRange full = NSMakeRange(0, haystack.length);
  return [s_sensitive_re numberOfMatchesInString:haystack options:0 range:full] > 0;
}

NSString* ExtractAxValueString(id boxObj) {
  if (![boxObj isKindOfClass:[NSDictionary class]]) {
    return @"";
  }
  id val = ((NSDictionary*)boxObj)[@"value"];
  if ([val isKindOfClass:[NSString class]]) {
    return (NSString*)val;
  }
  if ([val isKindOfClass:[NSNumber class]]) {
    return [((NSNumber*)val) stringValue];
  }
  return @"";
}

bool ExtractAxValueBool(id boxObj) {
  if (![boxObj isKindOfClass:[NSDictionary class]]) {
    return false;
  }
  id val = ((NSDictionary*)boxObj)[@"value"];
  if ([val isKindOfClass:[NSNumber class]]) {
    return [((NSNumber*)val) boolValue];
  }
  if ([val isKindOfClass:[NSString class]]) {
    NSString* lower = [((NSString*)val) lowercaseString];
    return [lower isEqualToString:@"true"] || [lower isEqualToString:@"plaintext"] ||
           [lower isEqualToString:@"richtext"];
  }
  return false;
}

NSString* CollapseWhitespace(NSString* raw, NSUInteger maxLen) {
  if (!raw) return @"";
  const NSUInteger len = raw.length;
  if (len == 0) return @"";

  // Fast single-pass UTF-16 scan: avoids NSArray/NSMutableArray allocations for thousands of AX nodes.
  const NSUInteger scanLimit = std::min<NSUInteger>(len, maxLen * 3 + 32);
  unichar stackBuf[512];
  std::vector<unichar> heapBuf;
  unichar* outBuf = (maxLen + 2 <= 512) ? stackBuf : nullptr;
  if (!outBuf) {
    heapBuf.resize(maxLen + 2);
    outBuf = heapBuf.data();
  }

  NSUInteger outCount = 0;
  bool inSpace = true;  // trims leading whitespace
  for (NSUInteger i = 0; i < scanLimit && outCount < maxLen; ++i) {
    const unichar ch = [raw characterAtIndex:i];
    const bool isWs = (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' ||
                       ch == 0x00A0 || ch == 0x200B);
    if (isWs) {
      if (!inSpace && outCount < maxLen) {
        outBuf[outCount++] = ' ';
        inSpace = true;
      }
    } else {
      outBuf[outCount++] = ch;
      inSpace = false;
    }
  }
  if (outCount > 0 && outBuf[outCount - 1] == ' ') {
    --outCount;
  }
  if (outCount == 0) return @"";
  return [NSString stringWithCharacters:outBuf length:outCount];
}

bool IsIgnorableRawAxNode(NSDictionary* axNode) {
  if ([axNode[@"ignored"] isKindOfClass:[NSNumber class]] &&
      [axNode[@"ignored"] boolValue]) {
    return true;
  }
  NSString* roleRaw = ExtractAxValueString(axNode[@"role"]);
  if (roleRaw.length == 0) return true;
  return [roleRaw caseInsensitiveCompare:@"none"] == NSOrderedSame ||
         [roleRaw caseInsensitiveCompare:@"generic"] == NSOrderedSame ||
         [roleRaw caseInsensitiveCompare:@"inlinetextbox"] == NSOrderedSame;
}

std::string ScrubSensitiveUrlQueryParams(const char* raw_url) {
  if (!raw_url || *raw_url == '\0') return {};
  std::string url(raw_url);
  const size_t q_pos = url.find('?');
  if (q_pos == std::string::npos) return url;

  const size_t frag_pos = url.find('#', q_pos + 1);
  const std::string_view query_view(
      url.data() + q_pos + 1,
      (frag_pos == std::string::npos ? url.size() : frag_pos) - (q_pos + 1));

  std::string out;
  out.reserve(url.size());
  out.append(url, 0, q_pos + 1);

  size_t cursor = 0;
  bool first = true;
  while (cursor <= query_view.size()) {
    const size_t amp = query_view.find('&', cursor);
    const std::string_view pair =
        (amp == std::string_view::npos)
            ? query_view.substr(cursor)
            : query_view.substr(cursor, amp - cursor);
    if (!first) out.push_back('&');
    first = false;

    const size_t eq = pair.find('=');
    if (eq == std::string_view::npos) {
      out.append(pair);
    } else {
      const std::string_view key = pair.substr(0, eq);
      std::string lower_key;
      lower_key.reserve(key.size());
      for (unsigned char c : key) {
        lower_key.push_back(
            static_cast<char>((c >= 'A' && c <= 'Z') ? (c | 0x20) : c));
      }
      const bool sensitive =
          lower_key.find("token") != std::string::npos ||
          lower_key.find("key") != std::string::npos ||
          lower_key.find("secret") != std::string::npos ||
          lower_key.find("password") != std::string::npos ||
          lower_key.find("passwd") != std::string::npos ||
          lower_key.find("auth") != std::string::npos ||
          lower_key == "sig" || lower_key == "signature" ||
          lower_key == "session" || lower_key == "sessionid" ||
          lower_key == "code";
      out.append(key);
      out.push_back('=');
      if (sensitive) {
        out.append("[REDACTED]");
      } else {
        out.append(pair.substr(eq + 1));
      }
    }
    if (amp == std::string_view::npos) break;
    cursor = amp + 1;
  }

  if (frag_pos != std::string::npos) {
    out.append(url, frag_pos, std::string::npos);
  }
  return out;
}

std::string TruncateValidUtf8(const char* utf8, size_t max_bytes) {
  if (!utf8 || *utf8 == '\0') return {};
  const size_t len = std::strlen(utf8);
  if (len <= max_bytes) {
    return std::string(utf8, len);
  }
  size_t cut = max_bytes;
  // If `utf8[cut]` is a UTF-8 continuation byte (`10xxxxxx`), back up to the lead byte
  // so we never split a multi-byte character (which causes NSString UTF-8 init to return nil!).
  while (cut > 0 && (static_cast<unsigned char>(utf8[cut]) & 0xC0) == 0x80) {
    --cut;
  }
  return std::string(utf8, cut);
}

bool IsStructuredJsonMime(const std::string& mime) {
  std::string lower;
  lower.reserve(mime.size());
  for (unsigned char c : mime) {
    lower.push_back(static_cast<char>(std::tolower(c)));
  }
  return lower.find("application/json") != std::string::npos ||
         lower.find("+json") != std::string::npos ||
         lower.find("graphql") != std::string::npos ||
         lower.find("text/json") != std::string::npos;
}

}  // namespace

char* arko_cef_transform_cdp_ax_nodes_array(
    NSArray* rawNodes,
    const char* source_tag,
    int32_t* out_ref_ids,
    int32_t* out_backend_node_ids,
    bool* out_sensitive_flags,
    NSMutableArray<NSString*>* out_session_ids,
    int32_t max_mappings,
    int32_t* out_mapping_count) {
  if (out_mapping_count) {
    *out_mapping_count = 0;
  }
  if (out_session_ids) {
    [out_session_ids removeAllObjects];
  }
  const char* resolved_source =
      (source_tag && *source_tag != '\0') ? source_tag : "chromium_ax_tree";
  if (!rawNodes || rawNodes.count == 0) {
    std::string empty_json = std::string("{\"ok\":false,\"source\":\"") +
                             resolved_source +
                             "\",\"excerpt\":\"\",\"nodes\":[]}";
    return DuplicateCString(empty_json);
  }

  @autoreleasepool {
    static NSSet<NSString*>* s_interactive_roles = nil;
    static NSSet<NSString*>* s_editable_roles = nil;
    static NSSet<NSString*>* s_text_roles = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      s_interactive_roles = [NSSet setWithArray:@[
        @"button", @"link", @"textbox", @"searchbox", @"combobox", @"listbox",
        @"menuitem", @"menuitemcheckbox", @"menuitemradio", @"checkbox",
        @"radio", @"switch", @"tab", @"slider", @"spinbutton", @"option",
        @"treeitem", @"disclosuretriangle", @"popbutton"
      ]];
      s_editable_roles = [NSSet setWithArray:@[
        @"textbox", @"searchbox", @"combobox", @"spinbutton"
      ]];
      s_text_roles = [NSSet setWithArray:@[
        @"heading", @"statictext", @"paragraph", @"listitem", @"blockquote",
        @"code", @"cell", @"gridcell"
      ]];
    });

    NSMutableArray<NSDictionary*>* outNodes = [NSMutableArray arrayWithCapacity:64];
    NSMutableArray<NSString*>* excerptChunks = [NSMutableArray arrayWithCapacity:64];
    NSUInteger excerptCharCount = 0;
    NSString* lastExcerptLine = @"";
    std::unordered_set<std::string> seenCompositeBackendIds;

    int32_t nextRefId = 1;
    int32_t mappedCount = 0;

    for (id item in rawNodes) {
      if (![item isKindOfClass:[NSDictionary class]]) continue;
      NSDictionary* axNode = (NSDictionary*)item;

      if ([axNode[@"ignored"] isKindOfClass:[NSNumber class]] &&
          [axNode[@"ignored"] boolValue]) {
        continue;
      }

      NSString* roleRaw = [ExtractAxValueString(axNode[@"role"]) lowercaseString];
      if (roleRaw.length == 0 || [roleRaw isEqualToString:@"none"] ||
          [roleRaw isEqualToString:@"generic"] ||
          [roleRaw isEqualToString:@"inlinetextbox"]) {
        continue;
      }

      NSString* nameStr = CollapseWhitespace(ExtractAxValueString(axNode[@"name"]), 140);
      NSString* valStr = CollapseWhitespace(ExtractAxValueString(axNode[@"value"]), 90);
      NSString* descStr = CollapseWhitespace(ExtractAxValueString(axNode[@"description"]), 90);

      bool isDisabled = false;
      bool isProtectedPassword = false;
      bool propEditable = false;
      bool propFocusable = false;
      NSString* inputTypeStr = @"";

      if ([axNode[@"properties"] isKindOfClass:[NSArray class]]) {
        for (id propItem in (NSArray*)axNode[@"properties"]) {
          if (![propItem isKindOfClass:[NSDictionary class]]) continue;
          NSDictionary* prop = (NSDictionary*)propItem;
          NSString* propName = [prop[@"name"] isKindOfClass:[NSString class]]
                                   ? [(NSString*)prop[@"name"] lowercaseString]
                                   : @"";
          if ([propName isEqualToString:@"disabled"]) {
            isDisabled = ExtractAxValueBool(prop[@"value"]);
          } else if ([propName isEqualToString:@"protected"]) {
            isProtectedPassword = ExtractAxValueBool(prop[@"value"]);
          } else if ([propName isEqualToString:@"editable"]) {
            propEditable = ExtractAxValueBool(prop[@"value"]);
          } else if ([propName isEqualToString:@"focusable"]) {
            propFocusable = ExtractAxValueBool(prop[@"value"]);
          } else if ([propName isEqualToString:@"inputtype"]) {
            inputTypeStr = [ExtractAxValueString(prop[@"value"]) lowercaseString];
          }
        }
      }

      const bool hasPasswordMaskBullets =
          (valStr.length >= 2 &&
           [valStr rangeOfString:@"\u2022\u2022"].location != NSNotFound);
      if (hasPasswordMaskBullets) {
        isProtectedPassword = true;
      }

      if (excerptCharCount < 8000 && [s_text_roles containsObject:roleRaw] &&
          !hasPasswordMaskBullets &&
          [nameStr rangeOfString:@"\u2022\u2022"].location == NSNotFound) {
        NSString* textPiece = nameStr.length > 0 ? nameStr : valStr;
        if (textPiece.length > 1 && ![textPiece isEqualToString:lastExcerptLine]) {
          NSString* formatted = [roleRaw isEqualToString:@"heading"]
                                    ? [NSString stringWithFormat:@"## %@", textPiece]
                                    : textPiece;
          [excerptChunks addObject:formatted];
          excerptCharCount += formatted.length + 1;
          lastExcerptLine = textPiece;
        }
      }

      if (isDisabled || nextRefId > 80 ||
          [roleRaw isEqualToString:@"statictext"]) {
        continue;
      }

      int32_t backendId = 0;
      if ([axNode[@"backendDOMNodeId"] isKindOfClass:[NSNumber class]]) {
        backendId = [axNode[@"backendDOMNodeId"] intValue];
      }
      NSString* sessionTag = [axNode[@"__arkoSessionId"] isKindOfClass:[NSString class]]
                                 ? (NSString*)axNode[@"__arkoSessionId"]
                                 : @"";
      std::string compositeKey =
          std::string([sessionTag UTF8String] ?: "") + ":" + std::to_string(backendId);
      if (backendId <= 0 || seenCompositeBackendIds.count(compositeKey) > 0) {
        continue;
      }

      const bool isEditable = [s_editable_roles containsObject:roleRaw] || propEditable;
      const bool isInteractive = [s_interactive_roles containsObject:roleRaw] ||
                                 isEditable ||
                                 (propFocusable && nameStr.length > 0 &&
                                  ![roleRaw isEqualToString:@"rootwebarea"] &&
                                  ![roleRaw isEqualToString:@"webarea"]);
      if (!isInteractive) {
        continue;
      }

      const bool isSensitive =
          isProtectedPassword ||
          [inputTypeStr isEqualToString:@"password"] ||
          ContainsCaseInsensitiveToken(roleRaw) ||
          ContainsCaseInsensitiveToken(inputTypeStr) ||
          ContainsCaseInsensitiveToken(nameStr) ||
          ContainsCaseInsensitiveToken(descStr);

      NSString* displayLabel = nameStr.length > 0
                                   ? nameStr
                                   : (descStr.length > 0 ? descStr : roleRaw);
      if (displayLabel.length > 96) {
        displayLabel = [displayLabel substringToIndex:96];
      }

      if (!isEditable && !isSensitive &&
          [displayLabel isEqualToString:roleRaw] && valStr.length == 0) {
        continue;
      }

      seenCompositeBackendIds.insert(compositeKey);
      const int32_t assignedRef = nextRefId++;

      if (out_ref_ids && out_backend_node_ids && out_sensitive_flags &&
          mappedCount < max_mappings) {
        out_ref_ids[mappedCount] = assignedRef;
        out_backend_node_ids[mappedCount] = backendId;
        out_sensitive_flags[mappedCount] = isSensitive;
        if (out_session_ids) {
          [out_session_ids addObject:sessionTag];
        }
        ++mappedCount;
      }

      NSString* frameTag = [axNode[@"frameId"] isKindOfClass:[NSString class]]
                               ? (NSString*)axNode[@"frameId"]
                               : @"";

      [outNodes addObject:@{
        @"id" : @(assignedRef),
        @"role" : isSensitive ? @"password" : roleRaw,
        @"label" : displayLabel,
        @"value" : isSensitive ? @"" : (valStr ?: @""),
        @"interactive" : @YES,
        @"editable" : @(isEditable),
        @"backendDOMNodeId" : @(backendId),
        @"frameId" : frameTag,
        @"sessionId" : sessionTag
      }];
    }

    if (out_mapping_count) {
      *out_mapping_count = mappedCount;
    }

    NSString* fullExcerpt = [excerptChunks componentsJoinedByString:@"\n"];
    if (fullExcerpt.length > 8000) {
      fullExcerpt = [fullExcerpt substringToIndex:8000];
    }

    NSString* sourceNs = [NSString stringWithUTF8String:resolved_source] ?: @"chromium_ax_tree";
    NSDictionary* payload = @{
      @"ok" : @YES,
      @"source" : sourceNs,
      @"excerpt" : fullExcerpt ?: @"",
      @"nodes" : outNodes
    };
    NSData* outData = [NSJSONSerialization dataWithJSONObject:payload
                                                      options:0
                                                        error:nil];
    if (!outData) {
      std::string empty_json = std::string("{\"ok\":false,\"source\":\"") +
                               resolved_source +
                               "\",\"excerpt\":\"\",\"nodes\":[]}";
      return DuplicateCString(empty_json);
    }
    std::string utf8(static_cast<const char*>(outData.bytes), outData.length);
    return DuplicateCString(utf8);
  }
}

bool arko_cef_extract_cdp_box_model_center_dict(NSDictionary* root,
                                                double* out_x,
                                                double* out_y) {
  if (!root || !out_x || !out_y) return false;
  NSDictionary* model = [root[@"model"] isKindOfClass:[NSDictionary class]]
                            ? (NSDictionary*)root[@"model"]
                            : root;
  NSArray* quad = nil;
  if ([model[@"border"] isKindOfClass:[NSArray class]] &&
      ((NSArray*)model[@"border"]).count >= 8) {
    quad = (NSArray*)model[@"border"];
  } else if ([model[@"content"] isKindOfClass:[NSArray class]] &&
             ((NSArray*)model[@"content"]).count >= 8) {
    quad = (NSArray*)model[@"content"];
  }
  if (!quad) return false;

  double sumX = 0.0;
  double sumY = 0.0;
  for (int i = 0; i < 4; ++i) {
    id vx = quad[i * 2];
    id vy = quad[i * 2 + 1];
    if (![vx isKindOfClass:[NSNumber class]] ||
        ![vy isKindOfClass:[NSNumber class]]) {
      return false;
    }
    sumX += [((NSNumber*)vx) doubleValue];
    sumY += [((NSNumber*)vy) doubleValue];
  }
  *out_x = sumX * 0.25;
  *out_y = sumY * 0.25;
  return std::isfinite(*out_x) && std::isfinite(*out_y);
}

extern "C" {

void arko_cef_free_utf8(char* str) {
  if (str) {
    std::free(str);
  }
}

char* arko_cef_transform_cdp_ax_tree_json(const char* raw_cdp_result_utf8,
                                          int32_t* out_ref_ids,
                                          int32_t* out_backend_node_ids,
                                          bool* out_sensitive_flags,
                                          int32_t max_mappings,
                                          int32_t* out_mapping_count) {
  if (out_mapping_count) {
    *out_mapping_count = 0;
  }
  if (!raw_cdp_result_utf8 || *raw_cdp_result_utf8 == '\0') {
    return DuplicateCString(
        "{\"ok\":false,\"source\":\"chromium_ax_tree\",\"excerpt\":\"\",\"nodes\":[]}");
  }

  @autoreleasepool {
    NSData* data = [NSData dataWithBytesNoCopy:const_cast<char*>(raw_cdp_result_utf8)
                                        length:std::strlen(raw_cdp_result_utf8)
                                  freeWhenDone:NO];
    if (!data) {
      return DuplicateCString(
          "{\"ok\":false,\"source\":\"chromium_ax_tree\",\"excerpt\":\"\",\"nodes\":[]}");
    }
    id rootObj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![rootObj isKindOfClass:[NSDictionary class]]) {
      return DuplicateCString(
          "{\"ok\":false,\"source\":\"chromium_ax_tree\",\"excerpt\":\"\",\"nodes\":[]}");
    }
    NSDictionary* rootDict = (NSDictionary*)rootObj;
    NSArray* rawNodes = [rootDict[@"nodes"] isKindOfClass:[NSArray class]]
                            ? (NSArray*)rootDict[@"nodes"]
                            : nil;
    return arko_cef_transform_cdp_ax_nodes_array(
        rawNodes, "chromium_ax_tree", out_ref_ids, out_backend_node_ids,
        out_sensitive_flags, nil, max_mappings, out_mapping_count);
  }
}

bool arko_cef_extract_cdp_box_model_center(const char* raw_box_model_json_utf8,
                                           double* out_x,
                                           double* out_y) {
  if (!raw_box_model_json_utf8 || !out_x || !out_y) return false;
  @autoreleasepool {
    NSData* data =
        [NSData dataWithBytesNoCopy:const_cast<char*>(raw_box_model_json_utf8)
                             length:std::strlen(raw_box_model_json_utf8)
                       freeWhenDone:NO];
    if (!data) return false;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![obj isKindOfClass:[NSDictionary class]]) return false;
    return arko_cef_extract_cdp_box_model_center_dict((NSDictionary*)obj, out_x, out_y);
  }
}

bool arko_cef_partition_uses_global_context(const char* partition_id) {
  if (!partition_id || *partition_id == '\0') {
    return true;
  }
  std::string lower;
  for (const unsigned char* p = reinterpret_cast<const unsigned char*>(partition_id);
       *p != '\0'; ++p) {
    if (!std::isspace(*p)) {
      lower.push_back(static_cast<char>(std::tolower(*p)));
    }
  }
  return lower.empty() || lower == "default" || lower == "persist:default" ||
         lower == "profile-personal" || lower == "persist:profile-personal";
}

bool arko_cef_should_use_chrome_runtime(const char* /*tab_id*/, const char* /*url*/) {
  // Route A Architecture: 100% pure `CEF_RUNTIME_STYLE_CHROME` across all web pages,
  // extension surfaces, and offscreen Shadow Agent surfaces. Alloy/OSR is permanently removed.
  return true;
}

}  // extern "C"

// ============================================================================
// Resident Incremental AXTree Delta Store (`ArkoAxTreeCacheRef`)
// ============================================================================

struct ArkoAxSessionPartition {
  bool seeded = false;
  std::vector<std::string> ordered_ids;
  std::unordered_map<std::string, NSDictionary*> nodes_by_id;
};

struct ArkoAxTreeCacheOpaque {
  uint64_t generation = 0;
  uint64_t memoized_generation = UINT64_MAX;
  std::string memoized_json;
  std::vector<int32_t> memoized_ref_ids;
  std::vector<int32_t> memoized_backend_ids;
  std::vector<bool> memoized_sensitive_flags;
  std::vector<std::string> memoized_session_ids;
  std::vector<std::string> session_order;
  std::unordered_map<std::string, ArkoAxSessionPartition> sessions;
};

namespace {

NSArray* ExtractCdpNodesArrayFromPayload(const char* raw_utf8) {
  if (!raw_utf8 || *raw_utf8 == '\0') return nil;
  NSData* data = [NSData dataWithBytesNoCopy:const_cast<char*>(raw_utf8)
                                      length:std::strlen(raw_utf8)
                                freeWhenDone:NO];
  if (!data) return nil;
  id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
  if ([parsed isKindOfClass:[NSArray class]]) {
    return (NSArray*)parsed;
  }
  if ([parsed isKindOfClass:[NSDictionary class]]) {
    NSDictionary* dict = (NSDictionary*)parsed;
    if ([dict[@"nodes"] isKindOfClass:[NSArray class]]) {
      return (NSArray*)dict[@"nodes"];
    }
    if ([dict[@"root"] isKindOfClass:[NSDictionary class]]) {
      return @[ dict[@"root"] ];
    }
  }
  return nil;
}

void UpsertNodesIntoPartition(ArkoAxSessionPartition& part,
                              const std::string& session_id,
                              NSArray* rawNodes) {
  NSString* sidNs = [NSString stringWithUTF8String:session_id.c_str()] ?: @"";
  for (id item in rawNodes) {
    if (![item isKindOfClass:[NSDictionary class]]) continue;
    NSDictionary* nodeDict = (NSDictionary*)item;
    NSString* nodeIdNs = nil;
    if ([nodeDict[@"nodeId"] isKindOfClass:[NSString class]]) {
      nodeIdNs = (NSString*)nodeDict[@"nodeId"];
    } else if ([nodeDict[@"nodeId"] isKindOfClass:[NSNumber class]]) {
      nodeIdNs = [((NSNumber*)nodeDict[@"nodeId"]) stringValue];
    }
    if (!nodeIdNs || nodeIdNs.length == 0) continue;
    std::string nodeKey([nodeIdNs UTF8String]);

    // Drop ~85% of ignored/generic/inlineTextBox AX nodes BEFORE mutableCopy allocation!
    // If an existing stored node transitions to ignored on a delta update, tombstoning it
    // (`it->second = nil`) removes it from future exports in O(1).
    if (IsIgnorableRawAxNode(nodeDict)) {
      auto it = part.nodes_by_id.find(nodeKey);
      if (it != part.nodes_by_id.end()) {
        it->second = nil;
      }
      continue;
    }

    NSMutableDictionary* tagged = [nodeDict mutableCopy];
    tagged[@"__arkoSessionId"] = sidNs;
    auto it = part.nodes_by_id.find(nodeKey);
    if (it == part.nodes_by_id.end()) {
      part.ordered_ids.push_back(nodeKey);
      part.nodes_by_id.emplace(nodeKey, tagged);
    } else {
      it->second = tagged;
    }
  }
}

}  // namespace

bool arko_ax_cache_seed_session_nodes(ArkoAxTreeCacheRef cache,
                                      const char* session_id,
                                      NSArray* raw_nodes) {
  if (!cache || !raw_nodes || raw_nodes.count == 0) return false;
  @autoreleasepool {
    const std::string sid = session_id ? session_id : "";
    if (cache->sessions.find(sid) == cache->sessions.end()) {
      cache->session_order.push_back(sid);
    }
    ArkoAxSessionPartition& part = cache->sessions[sid];
    part.ordered_ids.clear();
    part.nodes_by_id.clear();
    part.ordered_ids.reserve(std::min<NSUInteger>(raw_nodes.count, 256));
    UpsertNodesIntoPartition(part, sid, raw_nodes);
    part.seeded = true;
    cache->generation += 1;
    return true;
  }
}

bool arko_ax_cache_apply_delta_nodes(ArkoAxTreeCacheRef cache,
                                     const char* session_id,
                                     NSArray* delta_nodes) {
  if (!cache || !delta_nodes || delta_nodes.count == 0) return false;
  @autoreleasepool {
    const std::string sid = session_id ? session_id : "";
    auto it = cache->sessions.find(sid);
    if (it == cache->sessions.end() || !it->second.seeded) {
      return false;
    }
    UpsertNodesIntoPartition(it->second, sid, delta_nodes);
    cache->generation += 1;
    return true;
  }
}

extern "C" {

ArkoAxTreeCacheRef arko_ax_cache_create(void) {
  return new ArkoAxTreeCacheOpaque();
}

void arko_ax_cache_destroy(ArkoAxTreeCacheRef cache) {
  delete cache;
}

bool arko_ax_cache_seed_session_json(ArkoAxTreeCacheRef cache,
                                     const char* session_id,
                                     const char* raw_cdp_result_utf8) {
  if (!cache || !raw_cdp_result_utf8) return false;
  @autoreleasepool {
    NSArray* rawNodes = ExtractCdpNodesArrayFromPayload(raw_cdp_result_utf8);
    return arko_ax_cache_seed_session_nodes(cache, session_id, rawNodes);
  }
}

bool arko_ax_cache_apply_delta_json(ArkoAxTreeCacheRef cache,
                                    const char* session_id,
                                    const char* raw_nodes_updated_utf8) {
  if (!cache || !raw_nodes_updated_utf8) return false;
  @autoreleasepool {
    NSArray* deltaNodes = ExtractCdpNodesArrayFromPayload(raw_nodes_updated_utf8);
    return arko_ax_cache_apply_delta_nodes(cache, session_id, deltaNodes);
  }
}

void arko_ax_cache_invalidate_session(ArkoAxTreeCacheRef cache,
                                      const char* session_id) {
  if (!cache) return;
  const std::string sid = session_id ? session_id : "";
  auto it = cache->sessions.find(sid);
  if (it != cache->sessions.end()) {
    cache->sessions.erase(it);
    cache->session_order.erase(
        std::remove(cache->session_order.begin(), cache->session_order.end(), sid),
        cache->session_order.end());
    cache->generation += 1;
  }
}

bool arko_ax_cache_is_seeded(ArkoAxTreeCacheRef cache) {
  if (!cache || cache->sessions.empty()) return false;
  for (const auto& kv : cache->sessions) {
    if (kv.second.seeded) {
      return true;
    }
  }
  return false;
}

uint64_t arko_ax_cache_generation(ArkoAxTreeCacheRef cache) {
  return cache ? cache->generation : 0;
}

}  // extern "C"

char* arko_ax_cache_export_snapshot_with_sessions(
    ArkoAxTreeCacheRef cache,
    int32_t* out_ref_ids,
    int32_t* out_backend_node_ids,
    bool* out_sensitive_flags,
    NSMutableArray<NSString*>* out_session_ids,
    int32_t max_mappings,
    int32_t* out_mapping_count) {
  if (out_mapping_count) {
    *out_mapping_count = 0;
  }
  if (out_session_ids) {
    [out_session_ids removeAllObjects];
  }
  if (!arko_ax_cache_is_seeded(cache)) {
    return DuplicateCString(
        "{\"ok\":false,\"source\":\"chromium_ax_incremental_cache\",\"excerpt\":\"\",\"nodes\":[]}");
  }

  if (cache->memoized_generation == cache->generation &&
      !cache->memoized_json.empty()) {
    const int32_t cap = std::max<int32_t>(0, max_mappings);
    const int32_t n = std::min<int32_t>(
        cap, static_cast<int32_t>(cache->memoized_ref_ids.size()));
    for (int32_t i = 0; i < n; ++i) {
      if (out_ref_ids) out_ref_ids[i] = cache->memoized_ref_ids[i];
      if (out_backend_node_ids) out_backend_node_ids[i] = cache->memoized_backend_ids[i];
      if (out_sensitive_flags) out_sensitive_flags[i] = cache->memoized_sensitive_flags[i];
      if (out_session_ids &&
          static_cast<size_t>(i) < cache->memoized_session_ids.size()) {
        NSString* sidNs =
            [NSString stringWithUTF8String:cache->memoized_session_ids[i].c_str()] ?: @"";
        [out_session_ids addObject:sidNs];
      }
    }
    if (out_mapping_count) {
      *out_mapping_count = n;
    }
    return DuplicateCString(cache->memoized_json);
  }

  @autoreleasepool {
    NSMutableArray<NSDictionary*>* merged = [NSMutableArray arrayWithCapacity:256];
    for (const std::string& sid : cache->session_order) {
      auto s_it = cache->sessions.find(sid);
      if (s_it == cache->sessions.end() || !s_it->second.seeded) continue;
      const ArkoAxSessionPartition& part = s_it->second;
      for (const std::string& nid : part.ordered_ids) {
        auto n_it = part.nodes_by_id.find(nid);
        if (n_it != part.nodes_by_id.end() && n_it->second != nil) {
          [merged addObject:n_it->second];
        }
      }
    }

    constexpr int32_t kMaxRefs = 96;
    int32_t refs[kMaxRefs] = {};
    int32_t backends[kMaxRefs] = {};
    bool sens[kMaxRefs] = {};
    int32_t count = 0;
    NSMutableArray<NSString*>* sids = [NSMutableArray arrayWithCapacity:kMaxRefs];

    // Direct in-memory NSArray transform: eliminates full-AXTree JSON serialize + re-parse!
    char* transformed = arko_cef_transform_cdp_ax_nodes_array(
        merged, "chromium_ax_incremental_cache", refs, backends, sens, sids,
        kMaxRefs, &count);
    std::string json_str = transformed ? transformed : "";
    arko_cef_free_utf8(transformed);

    cache->memoized_generation = cache->generation;
    cache->memoized_json = json_str;
    cache->memoized_ref_ids.assign(refs, refs + count);
    cache->memoized_backend_ids.assign(backends, backends + count);
    cache->memoized_sensitive_flags.assign(sens, sens + count);
    cache->memoized_session_ids.clear();
    cache->memoized_session_ids.reserve(count);
    for (int32_t i = 0; i < count; ++i) {
      NSString* sidItem =
          (static_cast<NSUInteger>(i) < sids.count) ? sids[i] : @"";
      cache->memoized_session_ids.emplace_back([sidItem UTF8String] ?: "");
    }

    const int32_t cap = std::max<int32_t>(0, max_mappings);
    const int32_t n = std::min<int32_t>(cap, count);
    for (int32_t i = 0; i < n; ++i) {
      if (out_ref_ids) out_ref_ids[i] = refs[i];
      if (out_backend_node_ids) out_backend_node_ids[i] = backends[i];
      if (out_sensitive_flags) out_sensitive_flags[i] = sens[i];
      if (out_session_ids) {
        NSString* sidItem =
            (static_cast<NSUInteger>(i) < sids.count) ? sids[i] : @"";
        [out_session_ids addObject:sidItem];
      }
    }
    if (out_mapping_count) {
      *out_mapping_count = n;
    }
    return DuplicateCString(json_str);
  }
}

extern "C" {

char* arko_ax_cache_export_snapshot_json(ArkoAxTreeCacheRef cache,
                                         int32_t* out_ref_ids,
                                         int32_t* out_backend_node_ids,
                                         bool* out_sensitive_flags,
                                         int32_t max_mappings,
                                         int32_t* out_mapping_count) {
  return arko_ax_cache_export_snapshot_with_sessions(
      cache, out_ref_ids, out_backend_node_ids, out_sensitive_flags, nil,
      max_mappings, out_mapping_count);
}

// ============================================================================
// Bounded CDP `Network` Structured JSON/GraphQL API Response Ring-Buffer
// ============================================================================

struct ArkoNetworkApiEntry {
  std::string url;
  std::string method;
  int32_t status_code = 200;
  std::string mime_type;
  std::string body_preview;
};

struct ArkoNetworkApiRingOpaque {
  size_t capacity = 12;
  std::deque<ArkoNetworkApiEntry> entries;
};

ArkoNetworkApiRingRef arko_net_ring_create(size_t capacity) {
  auto* ring = new ArkoNetworkApiRingOpaque();
  ring->capacity = std::max<size_t>(1, std::min<size_t>(64, capacity));
  return ring;
}

void arko_net_ring_destroy(ArkoNetworkApiRingRef ring) {
  delete ring;
}

bool arko_net_ring_record(ArkoNetworkApiRingRef ring,
                          const char* url,
                          const char* method,
                          int32_t status_code,
                          const char* mime_type,
                          const char* body_utf8) {
  if (!ring || !url || *url == '\0' || !body_utf8 || *body_utf8 == '\0') {
    return false;
  }
  const std::string mime_str = mime_type ? mime_type : "";
  if (!IsStructuredJsonMime(mime_str)) {
    return false;
  }
  if (status_code < 200 || status_code >= 300) {
    return false;
  }

  // Scrub auth/cookie query parameters and cap preview to 2048 bytes on valid UTF-8 boundary
  std::string clean_url = ScrubSensitiveUrlQueryParams(url);
  std::string preview = TruncateValidUtf8(body_utf8, 2048);

  // Deduplicate consecutive identical URL updates in place
  for (auto it = ring->entries.begin(); it != ring->entries.end(); ++it) {
    if (it->url == clean_url) {
      ring->entries.erase(it);
      break;
    }
  }

  if (ring->entries.size() >= ring->capacity) {
    ring->entries.pop_front();
  }

  ArkoNetworkApiEntry item;
  item.url = std::move(clean_url);
  item.method = (method && *method != '\0') ? method : "GET";
  item.status_code = status_code;
  item.mime_type = mime_str;
  item.body_preview = std::move(preview);
  ring->entries.push_back(std::move(item));
  return true;
}

void arko_net_ring_clear(ArkoNetworkApiRingRef ring) {
  if (ring) {
    ring->entries.clear();
  }
}

char* arko_net_ring_export_json(ArkoNetworkApiRingRef ring) {
  if (!ring || ring->entries.empty()) {
    return DuplicateCString("[]");
  }
  @autoreleasepool {
    NSMutableArray<NSDictionary*>* arr =
        [NSMutableArray arrayWithCapacity:ring->entries.size()];
    // Most recent API payloads first
    for (auto it = ring->entries.rbegin(); it != ring->entries.rend(); ++it) {
      NSString* urlNs = [NSString stringWithUTF8String:it->url.c_str()] ?: @"";
      NSString* methodNs = [NSString stringWithUTF8String:it->method.c_str()] ?: @"GET";
      NSString* mimeNs = [NSString stringWithUTF8String:it->mime_type.c_str()] ?: @"application/json";
      NSString* bodyNs = [NSString stringWithUTF8String:it->body_preview.c_str()] ?: @"";
      if (urlNs.length == 0 || bodyNs.length == 0) continue;
      [arr addObject:@{
        @"url" : urlNs,
        @"method" : methodNs,
        @"status" : @(it->status_code),
        @"mimeType" : mimeNs,
        @"bodyPreview" : bodyNs
      }];
    }
    NSData* data = [NSJSONSerialization dataWithJSONObject:arr options:0 error:nil];
    if (!data || data.length == 0) {
      return DuplicateCString("[]");
    }
    std::string out(static_cast<const char*>(data.bytes), data.length);
    return DuplicateCString(out);
  }
}

}  // extern "C"
