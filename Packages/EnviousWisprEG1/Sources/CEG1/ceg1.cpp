#include "ceg1.h"

#include <algorithm>
#include <memory>
#include <sstream>
#include <string>
#include <vector>

#include <MNN/EG1Build.h>
#include <MNN/llm/llm.hpp>

using MNN::Transformer::ChatMessages;
using MNN::Transformer::Llm;
using MNN::Transformer::LlmStatus;

// Every function catches: nothing thrown may reach Swift.

struct CEG1Model {
    Llm *llm = nullptr;
    std::ostringstream text;
    std::string answer;
    int32_t cap = 0;

    ~CEG1Model() {
        if (llm != nullptr) Llm::destroy(llm);
    }
};

const char *ceg1_build(void) { return EG1_MNN_BUILD; }

CEG1Model *ceg1_load(const char *configPath, const char *settingsJSON) {
    try {
        auto model = std::make_unique<CEG1Model>();
        model->llm = Llm::createLLM(configPath);
        if (model->llm == nullptr || !model->llm->set_config(settingsJSON) || !model->llm->load()) {
            return nullptr;
        }
        return model.release();
    } catch (...) {
        return nullptr;
    }
}

bool ceg1_start(CEG1Model *model, const char *system, const char *user, int32_t maxTokens,
                int32_t tokenLimit) {
    try {
        Llm *llm = model->llm;
        llm->reset();
        model->text.str(std::string());
        model->text.clear();
        const std::vector<int> prompt = llm->tokenizer_encode(
            llm->apply_chat_template(ChatMessages{{"system", system}, {"user", user}}));
        const auto dictated = static_cast<int32_t>(llm->tokenizer_encode(user).size());
        const auto room = tokenLimit - static_cast<int32_t>(prompt.size());
        model->cap = std::min({maxTokens, std::max(128, 2 * dictated + 32), room});
        if (prompt.empty() || model->cap < 32) return false;
        llm->generate_init(&model->text, nullptr);
        llm->generate(prompt, 0);
        return true;
    } catch (...) {
        return false;
    }
}

int32_t ceg1_step(CEG1Model *model) {
    try {
        const auto *context = model->llm->getContext();
        if (context->status == LlmStatus::INTERNAL_ERROR) return CEG1_FAILED;
        if (model->llm->stoped()) return CEG1_STOPPED;
        if (context->gen_seq_len >= model->cap) return CEG1_CAPPED;
        model->llm->generate(1);
        return CEG1_MORE;
    } catch (...) {
        return CEG1_FAILED;
    }
}

const char *ceg1_answer(CEG1Model *model) {
    try {
        model->answer = model->text.str();
    } catch (...) {
        model->answer.clear();
    }
    return model->answer.c_str();
}

void ceg1_free(CEG1Model *model) { delete model; }
