#ifndef ARKO_WIN_WEBUI_WEBUI_PAGE_EVALUATION_H_
#define ARKO_WIN_WEBUI_WEBUI_PAGE_EVALUATION_H_

#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <utility>

#include "arko/linux/ac_linux_page_evaluation.h"
#include "arko/linux/ac_linux_page_operations.h"
#include "base/values.h"

namespace arko_win::webui_page {

struct PageReply {
  bool ok = false;
  base::Value value;
};

struct PageEvaluationStep {
  std::optional<std::string> script;
  PageReply refusal;
};

inline PageEvaluationStep PreparePageEvaluation(
    const base::ListValue* values,
    const arkocore::LinuxPageDigest& digest,
    const arkocore::LinuxPageJsonList& parse_list,
    std::span<const arkocore::LinuxPageOperation> operations =
        arkocore::kLinuxPageOperations) {
  if (!values || values->size() != 1 || !(*values)[0].is_string()) {
    return {std::nullopt,
            {false, base::Value("evaluate requires one script")}};
  }
  std::optional<std::string> script = arkocore::LinuxPageEvaluationScript(
      (*values)[0].GetString(), digest, parse_list, operations);
  if (!script) {
    return {std::nullopt,
            {false, base::Value(base::DictValue()
                                    .Set("code", "ERR_PAGE_EVALUATION_REFUSED")
                                    .Set("message",
                                         "Arko runs only its own page "
                                         "operations"))}};
  }
  return {std::move(script), {}};
}

struct PageEvaluationTicket {
  std::string claim;
  uint64_t claim_epoch = 0;
  uint64_t binding_generation = 0;
};

inline bool PageEvaluationStillCurrent(const PageEvaluationTicket& sent,
                                       const PageEvaluationTicket& now,
                                       bool same_document) {
  return same_document && !sent.claim.empty() && sent.claim == now.claim &&
         sent.claim_epoch == now.claim_epoch &&
         sent.binding_generation == now.binding_generation;
}

inline PageReply PageEvaluationUnavailable() {
  return {true, base::Value()};
}

inline PageReply PageEvaluationAnswered(const base::Value& value) {
  std::optional<std::string> result =
      arkocore::LinuxPageEvaluationResult(value);
  return {true, result ? base::Value(std::move(*result)) : base::Value()};
}

inline PageReply PageEvaluationFinished(bool still_current,
                                        const base::Value& value) {
  return still_current ? PageEvaluationAnswered(value)
                       : PageEvaluationUnavailable();
}

}

#endif
