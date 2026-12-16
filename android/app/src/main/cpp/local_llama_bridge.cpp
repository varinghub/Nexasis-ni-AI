#include <jni.h>
#include "llama.h"
#include "chat.h"
#include "mtmd.h"
#include "mtmd-helper.h"
#include <atomic>
#include <chrono>
#include <mutex>
#include <string>
#include <vector>
#include <stdexcept>
#include <algorithm>
static llama_model *model=nullptr;
static llama_context *ctx=nullptr;
static mtmd::context_ptr projector;
static common_chat_templates_ptr chat_templates;
static std::mutex mutex;
static std::atomic<bool> cancelled{false};
static void fail(JNIEnv *e,const char *message) { e->ThrowNew(e->FindClass("java/lang/IllegalStateException"),message); }
static void unload() { projector.reset(); chat_templates.reset(); if(ctx) llama_free(ctx); if(model) llama_model_free(model); ctx=nullptr; model=nullptr; }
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
static llama_context * make_context(int threads, int size) {
 auto cp=llama_context_default_params();
 cp.n_ctx=size; cp.n_batch=size<=1024?64:128; cp.n_ubatch=cp.n_batch;
 cp.n_threads=threads; cp.n_threads_batch=threads;
 cp.abort_callback=[](void*) { return cancelled.load(); };
 return llama_init_from_model(model,cp);
}

static llama_pos evaluate_media(JNIEnv *e, jobjectArray paths, jobjectArray kinds,
                                const std::string &marker, const common_chat_prompt &prompt) {
 const int size=e->GetArrayLength(paths);
 if(size != e->GetArrayLength(kinds) || size < 1 || size > 4) {
  throw std::runtime_error("Invalid media input.");
 }
 std::vector<mtmd::bitmap_ptr> bitmaps;
 for(int i=0; i<size; ++i) {
  if(cancelled) throw std::runtime_error("Generation cancelled.");
  auto path=(jstring)e->GetObjectArrayElement(paths,i);
  auto kind=(jstring)e->GetObjectArrayElement(kinds,i);
  const auto path_value=utf8(e,path);
  const bool audio=utf8(e,kind)=="audio";
  e->DeleteLocalRef(path);
  e->DeleteLocalRef(kind);
  auto result=mtmd_helper_bitmap_init_from_file(projector.get(),path_value.c_str(),false,
                                                mtmd_helper_init_opt_default());
  mtmd_helper::video_ptr video(result.video_ctx);
  mtmd::bitmap_ptr bitmap(result.bitmap);
  if(!bitmap || mtmd_bitmap_is_audio(bitmap.get()) != audio) {
   throw std::runtime_error("The local encoder could not read the prepared image or audio.");
  }
  bitmaps.push_back(std::move(bitmap));
 }

 // Keep the existing distinction between user text and template control tokens.
 std::vector<mtmd_input_text> texts;
 std::vector<mtmd_input_part> parts;
 texts.reserve(prompt.parts.size()+1);
 parts.reserve(prompt.parts.size()+size+1);
 auto add_text=[&](const char *data, size_t length, bool is_input) {
  if(length==0) return;
  texts.push_back({data,length,false,!is_input});
  parts.push_back({&texts.back(),nullptr});
 };
 bool inserted=false;
 for(const auto &part:prompt.parts) {
  const auto offset=part.text.find(marker);
  if(offset==std::string::npos) {
   add_text(part.text.data(),part.text.size(),part.is_input);
   continue;
  }
  if(inserted || part.text.find(marker,offset+marker.size())!=std::string::npos) {
   throw std::runtime_error("The model template repeated the attachment slot.");
  }
  inserted=true;
  add_text(part.text.data(),offset,part.is_input);
  for(const auto &bitmap:bitmaps) parts.push_back({nullptr,bitmap.get()});
  const size_t end=offset+marker.size();
  add_text(part.text.data()+end,part.text.size()-end,part.is_input);
 }
 if(!inserted) throw std::runtime_error("The model template discarded the attachment slot.");
 std::vector<const mtmd_input_part *> part_ptrs;
 for(const auto &part:parts) part_ptrs.push_back(&part);
 mtmd::input_chunks_ptr chunks(mtmd_input_chunks_init());
 if(mtmd_tokenize_from_parts(projector.get(),chunks.get(),part_ptrs.data(),part_ptrs.size(),true)!=0) {
  throw std::runtime_error("Attachment encoding could not be prepared. Check the model and projector pair.");
 }
 const size_t capacity=llama_n_ctx(ctx);
 if(std::max(mtmd_helper_get_n_tokens(chunks.get()),
             static_cast<size_t>(mtmd_helper_get_n_pos(chunks.get())))+512>capacity) {
  throw std::runtime_error("The attachment and conversation exceed the model context. Try a fresh chat or a shorter clip.");
 }
 llama_pos position=0;
 for(size_t i=0; i<mtmd_input_chunks_size(chunks.get()); ++i) {
  if(cancelled) throw std::runtime_error("Generation cancelled.");
  auto chunk=mtmd_input_chunks_get(chunks.get(),i);
  if(mtmd_helper_eval_chunk_single(projector.get(),ctx,chunk,position,0,128,
                                   i+1==mtmd_input_chunks_size(chunks.get()),&position)!=0) {
   throw std::runtime_error(cancelled?"Generation cancelled.":"Attachment encoding failed. Try a smaller model or attachment.");
  }
 }
 return position;
}
extern "C" JNIEXPORT void JNICALL Java_com_varinghub_nexasisni_LocalLlamaBridge_nativeCancel(JNIEnv*,jobject) { cancelled=true; }
extern "C" JNIEXPORT jboolean JNICALL Java_com_varinghub_nexasisni_LocalLlamaBridge_nativeIsCancelled(JNIEnv*,jobject) { return cancelled.load(); }
extern "C" JNIEXPORT void JNICALL Java_com_varinghub_nexasisni_LocalLlamaBridge_nativeResetCancel(JNIEnv*,jobject) { cancelled=false; }
extern "C" JNIEXPORT void JNICALL Java_com_varinghub_nexasisni_LocalLlamaBridge_nativeUnload(JNIEnv*,jobject) { std::lock_guard<std::mutex> g(mutex); unload(); }
static std::atomic<int> load_percent{0};
extern "C" JNIEXPORT jint JNICALL Java_com_varinghub_nexasisni_LocalLlamaBridge_nativeLoadPercent(JNIEnv*,jobject) {
 return load_percent.load();
}
extern "C" JNIEXPORT void JNICALL Java_com_varinghub_nexasisni_LocalLlamaBridge_nativeLoadModel(JNIEnv *e,jobject,jstring path,jint threads,jint context) {
 std::lock_guard<std::mutex> g(mutex);
 try {
  unload(); llama_backend_init(); load_percent=0;
  auto mp=llama_model_default_params(); mp.n_gpu_layers=0; mp.load_mode=LLAMA_LOAD_MODE_MMAP;
  mp.progress_callback=[](float fraction, void*) {
   load_percent=std::clamp(int(fraction*100),0,100);
   return !cancelled.load();
  };
  model=llama_model_load_from_file(utf8(e,path).c_str(),mp);
  if(cancelled) throw std::runtime_error("Model loading cancelled.");
  if(!model) throw std::runtime_error("Invalid or unsupported GGUF, or insufficient memory to load model.");
  ctx=make_context(threads,std::clamp(int(context),1024,4096));
  if(!ctx) throw std::runtime_error("Low memory: cannot allocate model context. Close other apps and reload the model.");
  chat_templates=common_chat_templates_init(model, "");
  if(!chat_templates) throw std::runtime_error("Model chat template could not be initialized.");
 } catch(const std::exception &x) { unload(); fail(e,x.what()); }
}
extern "C" JNIEXPORT jint JNICALL Java_com_varinghub_nexasisni_LocalLlamaBridge_nativeLoadProjector(JNIEnv *e,jobject,jstring path,jint threads) {
 std::lock_guard<std::mutex> g(mutex);
 try {
  if(!model || !ctx) throw std::runtime_error("Load a GGUF model before its matching projector.");
  char architecture[64]{};
  llama_model_meta_val_str(model,"general.architecture",architecture,sizeof(architecture));
  if(std::string(architecture).rfind("minimax",0)==0) {
   throw std::runtime_error("Multimodal attachments are unavailable for this model architecture.");
  }
  auto params=mtmd_context_params_default();
  params.use_gpu=false; params.warmup=false; params.print_timings=false;
  params.n_threads=threads; params.image_max_tokens=384;
  mtmd::context_ptr next(mtmd_init_from_file(utf8(e,path).c_str(),model,params));
  if(!next || !mtmd_helper_model_can_chat(ctx,next.get())) {
   throw std::runtime_error("The projector is incompatible with this model or cannot process chat attachments.");
  }
  llama_free(ctx);
  ctx=make_context(threads,4096);
  if(!ctx) throw std::runtime_error("Insufficient memory for the media model context. Try a smaller model.");
  projector=std::move(next);
  return (mtmd_support_vision(projector.get())?1:0) | (mtmd_support_audio(projector.get())?2:0);
 } catch(const std::exception &x) { fail(e,x.what()); return 0; }
}

static jbyteArray generate(JNIEnv *e,jobjectArray roles,jobjectArray contents,jint limit,jfloat temp,jobject callback,
                           jobjectArray mediaPaths=nullptr,jobjectArray mediaKinds=nullptr) {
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
  std::string marker="__nexasis_media_slot__";
  if(mediaPaths) {
   if(!projector || inputs.messages.empty() || inputs.messages.back().role!="user") {
    throw std::runtime_error("Load a compatible model and matching projector for this attachment.");
   }
   while(std::any_of(inputs.messages.begin(),inputs.messages.end(),[&](const auto &message) {
    return message.content.find(marker)!=std::string::npos;
   })) marker+="_";
   inputs.messages.back().content=marker+"\n"+inputs.messages.back().content;
  }
  const auto *vocab=llama_model_get_vocab(model);
  common_chat_session session(chat_templates.get(),vocab,inputs);
  llama_memory_clear(llama_get_memory(ctx),true);
  limit=std::clamp((int)limit,1,512);
  int count=0;
  if(mediaPaths) {
   progress(e,callback,"",0,"media");
   count=evaluate_media(e,mediaPaths,mediaKinds,marker,session.prompt());
  } else {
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
  count=tokens.size();
  limit=std::min(int(limit),int(llama_n_ctx(ctx))-count);
  if(count<=0 || limit<1) throw std::runtime_error("Context too long. Clear AI context or shorten your question.");

  const int batch_size=int(llama_n_batch(ctx));
  for(int i=0;i<count;i+=batch_size) {
   if(cancelled) throw std::runtime_error("Generation cancelled.");
   const int length=std::min(batch_size,count-i);
   std::vector<llama_pos> positions(length);
   for(int j=0;j<length;++j) positions[j]=i+j;
   auto batch=llama_batch_get_one(tokens.data()+i,length); batch.pos=positions.data();
   if(llama_decode(ctx,batch)!=0) throw std::runtime_error(cancelled?"Generation cancelled.":"Decoding failed. Free memory and reload model.");
  }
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
extern "C" JNIEXPORT jbyteArray JNICALL Java_com_varinghub_nexasisni_LocalLlamaBridge_nativeGenerate(
    JNIEnv *e,jobject,jobjectArray roles,jobjectArray contents,jint limit,jfloat temp,jobject callback) {
 return generate(e,roles,contents,limit,temp,callback);
}
extern "C" JNIEXPORT jbyteArray JNICALL Java_com_varinghub_nexasisni_LocalLlamaBridge_nativeGenerateMedia(
    JNIEnv *e,jobject,jobjectArray roles,jobjectArray contents,jint limit,jfloat temp,jobject callback,
    jobjectArray paths,jobjectArray kinds) {
 return generate(e,roles,contents,limit,temp,callback,paths,kinds);
}
