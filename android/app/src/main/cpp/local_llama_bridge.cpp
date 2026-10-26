#include <jni.h>
#include "llama.h"
#include "chat.h"
#include <atomic>
#include <chrono>
#include <mutex>
#include <string>
#include <vector>
#include <stdexcept>
#include <algorithm>
static llama_model *model=nullptr;
static llama_context *ctx=nullptr;
static common_chat_templates_ptr chat_templates;
static std::mutex mutex;
static std::atomic<bool> cancelled{false};
static void fail(JNIEnv *e,const char *message) { e->ThrowNew(e->FindClass("java/lang/IllegalStateException"),message); }
static void unload() { chat_templates.reset(); if(ctx) llama_free(ctx); if(model) llama_model_free(model); ctx=nullptr; model=nullptr; }
static std::string utf8(JNIEnv *e,jstring s) {
 auto cls=e->FindClass("java/lang/String");
 auto charset=e->NewStringUTF("UTF-8");
 auto bytes=(jbyteArray)e->CallObjectMethod(s,e->GetMethodID(cls,"getBytes","(Ljava/lang/String;)[B"),charset);
 std::string out(e->GetArrayLength(bytes),'\0'); e->GetByteArrayRegion(bytes,0,out.size(),reinterpret_cast<jbyte*>(out.data()));
 e->DeleteLocalRef(bytes); e->DeleteLocalRef(charset); e->DeleteLocalRef(cls); return out;
}
static void progress(JNIEnv *e,jobject callback,const std::string &text,int tokens,const char *phase) {
 if(!callback) return;
 auto cls=e->GetObjectClass(callback);
 auto method=e->GetMethodID(cls,"onProgress","([BILjava/lang/String;)V");
 auto bytes=e->NewByteArray(text.size());
 e->SetByteArrayRegion(bytes,0,text.size(),reinterpret_cast<const jbyte*>(text.data()));
 auto stage=e->NewStringUTF(phase);
 e->CallVoidMethod(callback,method,bytes,tokens,stage);
 e->DeleteLocalRef(stage); e->DeleteLocalRef(bytes); e->DeleteLocalRef(cls);
 if(e->ExceptionCheck()) throw std::runtime_error("Generation progress callback failed.");
}
extern "C" JNIEXPORT void JNICALL Java_com_varinghub_nexasisni_LocalLlamaBridge_nativeCancel(JNIEnv*,jobject) { cancelled=true; }
extern "C" JNIEXPORT void JNICALL Java_com_varinghub_nexasisni_LocalLlamaBridge_nativeResetCancel(JNIEnv*,jobject) { cancelled=false; }
extern "C" JNIEXPORT void JNICALL Java_com_varinghub_nexasisni_LocalLlamaBridge_nativeUnload(JNIEnv*,jobject) { std::lock_guard<std::mutex> g(mutex); unload(); }
extern "C" JNIEXPORT void JNICALL Java_com_varinghub_nexasisni_LocalLlamaBridge_nativeLoadModel(JNIEnv *e,jobject,jstring path,jint threads) {
 std::lock_guard<std::mutex> g(mutex);
 try {
  unload(); llama_backend_init(); cancelled=false;
  auto mp=llama_model_default_params(); mp.n_gpu_layers=0; mp.load_mode=LLAMA_LOAD_MODE_MMAP;
  model=llama_model_load_from_file(utf8(e,path).c_str(),mp);
  if(!model) throw std::runtime_error("Invalid or unsupported GGUF, or insufficient memory to load model.");
  auto cp=llama_context_default_params(); cp.n_ctx=2048; cp.n_batch=128; cp.n_ubatch=128; cp.n_threads=threads; cp.n_threads_batch=threads;
  cp.abort_callback=[](void*) { return cancelled.load(); };
  ctx=llama_init_from_model(model,cp);
  if(!ctx) throw std::runtime_error("Low memory: cannot allocate model context. Close other apps and reload the model.");
  chat_templates=common_chat_templates_init(model, "");
  if(!chat_templates) throw std::runtime_error("Model chat template could not be initialized.");
 } catch(const std::exception &x) { unload(); fail(e,x.what()); }
}
extern "C" JNIEXPORT jbyteArray JNICALL Java_com_varinghub_nexasisni_LocalLlamaBridge_nativeGenerate(JNIEnv *e,jobject,jobjectArray roles,jobjectArray contents,jint limit,jfloat temp,jobject callback) {
 std::lock_guard<std::mutex> g(mutex); llama_sampler *sampler=nullptr;
 try {
  if(!ctx) throw std::runtime_error("Model not loaded. Open Model Library and load a GGUF.");
  if(cancelled) throw std::runtime_error("Generation cancelled.");
  const int n=e->GetArrayLength(roles);
  if(n!=e->GetArrayLength(contents)) throw std::runtime_error("Invalid conversation.");
  progress(e,callback,"",0,"prompt");
  common_chat_templates_inputs inputs;
  inputs.enable_thinking=false;
  inputs.add_generation_prompt=true;
  for(int i=0;i<n;++i) {
   auto r=(jstring)e->GetObjectArrayElement(roles,i); auto c=(jstring)e->GetObjectArrayElement(contents,i);
   common_chat_msg message; message.role=utf8(e,r); message.content=utf8(e,c);
   e->DeleteLocalRef(r); e->DeleteLocalRef(c); inputs.messages.push_back(std::move(message));
  }
  const auto *vocab=llama_model_get_vocab(model);
  common_chat_session session(chat_templates.get(),vocab,inputs);
  // Template control tokens are parsed; literal file/user content cannot inject them.
  std::vector<llama_token> tokens;
  bool first=true;
  for(const auto &part:session.prompt().parts) {
   if(part.text.empty()) continue;
   int required=-llama_tokenize(vocab,part.text.data(),part.text.size(),nullptr,0,first,!part.is_input);
   if(required<0) throw std::runtime_error("Model tokenization failed.");
   std::vector<llama_token> next(required);
   int written=llama_tokenize(vocab,part.text.data(),part.text.size(),next.data(),next.size(),first,!part.is_input);
   if(written<0) throw std::runtime_error("Model tokenization failed.");
   tokens.insert(tokens.end(),next.begin(),next.begin()+written); first=false;
  }
  int count=tokens.size(); limit=std::clamp((int)limit,1,512);
  if(count<=0 || count+limit>(int)llama_n_ctx(ctx)) throw std::runtime_error("Context too long (2048 tokens including reply). Clear AI context or shorten your question.");

  llama_memory_clear(llama_get_memory(ctx),true);
  for(int i=0;i<count;i+=128) {
   if(cancelled) throw std::runtime_error("Generation cancelled.");
   const int length=std::min(128,count-i);
   std::vector<llama_pos> positions(length);
   for(int j=0;j<length;++j) positions[j]=i+j;
   auto batch=llama_batch_get_one(tokens.data()+i,length); batch.pos=positions.data();
   if(llama_decode(ctx,batch)!=0) throw std::runtime_error(cancelled?"Generation cancelled.":"Decoding failed. Free memory and reload model.");
  }
  sampler=llama_sampler_chain_init(llama_sampler_chain_default_params());
  if(temp<=0) llama_sampler_chain_add(sampler,llama_sampler_init_greedy());
  else { llama_sampler_chain_add(sampler,llama_sampler_init_top_k(40)); llama_sampler_chain_add(sampler,llama_sampler_init_penalties(llama_vocab_n_tokens(vocab),128,1.1f,0.0f,0.0f)); llama_sampler_chain_add(sampler,llama_sampler_init_top_p(0.9f,1)); llama_sampler_chain_add(sampler,llama_sampler_init_temp(temp)); llama_sampler_chain_add(sampler,llama_sampler_init_dist(LLAMA_DEFAULT_SEED)); }
  int generated_tokens=0;
  std::vector<llama_token> generated;
  auto last_progress=std::chrono::steady_clock::now();
  progress(e,callback,"",0,"generating");
  for(int i=0;i<limit;++i) {
   if(cancelled) throw std::runtime_error("Generation cancelled.");
   auto token=llama_sampler_sample(sampler,ctx,-1); if(llama_vocab_is_eog(vocab,token)) break;
   generated.push_back(token);
   // Fail explicitly rather than save a runaway repeated answer into history.
   for(size_t width=8;width<=32 && width*4<=generated.size();++width) {
    const auto end=generated.end(); bool repeated=true;
    for(int repeat=1;repeat<4 && repeated;++repeat)
     repeated=std::equal(end-width,end,end-width*(repeat+1));
    if(repeated) throw std::runtime_error("Model generation stopped: repetitive output detected. This answer was not saved. Try a fresh chat or another verified GGUF.");
   }
   std::vector<char> piece(256); int len=llama_token_to_piece(vocab,token,piece.data(),piece.size(),0,true);
   if(len<0) { piece.resize(-len); len=llama_token_to_piece(vocab,token,piece.data(),piece.size(),0,true); }
   if(len>0) {
    common_chat_input chunk; chunk.append(std::string(piece.data(),len),token);
    const auto &partial=session.feed(chunk);
    generated_tokens=i+1;
    auto now=std::chrono::steady_clock::now();
    if(i==0 || now-last_progress>=std::chrono::milliseconds(80)) {
     progress(e,callback,partial.content,generated_tokens,"generating"); last_progress=now;
    }
   }
   llama_pos position=count+i;
   auto batch=llama_batch_get_one(&token,1); batch.pos=&position;
   if(llama_decode(ctx,batch)!=0) throw std::runtime_error(cancelled?"Generation cancelled.":"Decoding failed. Free memory and reload model.");
  }
  llama_sampler_free(sampler); sampler=nullptr;
  const std::string output=session.finish().content;
  if(output.empty()) throw std::runtime_error("Model returned no final text. Try a shorter question.");
  progress(e,callback,output,generated_tokens,"complete");
  auto out=e->NewByteArray(output.size()); e->SetByteArrayRegion(out,0,output.size(),reinterpret_cast<const jbyte*>(output.data())); return out;
 } catch(const std::exception &x) { if(sampler) llama_sampler_free(sampler); fail(e,x.what()); return nullptr; }
}
