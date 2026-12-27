#include "events.h"
#include "path.h"
#include <cf/src/cf.h>
#include <oak/debug.h>

#if defined(GNUSTEP)
#include <sys/inotify.h>
#include <atomic>
#include <set>

// ===================================================================
// = The FSEvents API that events_t uses, on Linux's inotify.        =
// = Folders are watched recursively, as FSEvents does, up to        =
// = kMaxWatches folders and on the watched folder's file system.    =
// = inotify keeps no history: replaying history is reporting that   =
// = the whole folder must be scanned, then that history is done.    =
// ===================================================================

namespace
{
	typedef uint64_t FSEventStreamEventId;
	typedef uint32_t FSEventStreamEventFlags;

	enum : FSEventStreamEventFlags {
		kFSEventStreamCreateFlagNone           = 0x00,
		kFSEventStreamEventFlagMustScanSubDirs = 0x01,
		kFSEventStreamEventFlagHistoryDone     = 0x10,
	};

	struct inotify_stream_t;
	typedef inotify_stream_t* FSEventStreamRef;
	typedef inotify_stream_t const* ConstFSEventStreamRef;
	typedef void (*FSEventStreamCallback) (ConstFSEventStreamRef, void*, size_t, void*, FSEventStreamEventFlags const[], FSEventStreamEventId const[]);

	struct FSEventStreamContext
	{
		CFIndex version;
		void* info;
		void const* (*retain) (void const*);
		void (*release) (void const*);
		CFStringRef (*copyDescription) (void const*);
	};

	// Event ids grow across launches, as FSEvents' do, so a saved id is older than new ones.
	static std::atomic<uint64_t>& event_counter ()
	{
		static std::atomic<uint64_t> counter(uint64_t(time(nullptr)) << 20);
		return counter;
	}

	static FSEventStreamEventId FSEventsGetCurrentEventId ()
	{
		return event_counter();
	}

	struct inotify_stream_t
	{
		struct event_t { std::string path; FSEventStreamEventFlags flags; FSEventStreamEventId id; };

		struct state_t : std::enable_shared_from_this<state_t>
		{
			static size_t const kMaxWatches = 8192;
			static uint32_t const kMask = IN_CREATE|IN_DELETE|IN_MODIFY|IN_ATTRIB|IN_CLOSE_WRITE|IN_MOVED_FROM|IN_MOVED_TO|IN_DELETE_SELF|IN_MOVE_SELF|IN_ONLYDIR|IN_DONT_FOLLOW;

			FSEventStreamCallback callback;
			void* info;
			inotify_stream_t const* stream;
			std::string root;
			dev_t device = 0;
			double latency;
			int fd = -1;
			dispatch_queue_t queue = nullptr;
			dispatch_source_t source = nullptr;

			std::mutex mutex; // guards what follows
			std::map<int, std::string> watches;
			std::map<std::string, FSEventStreamEventFlags> pending;
			std::vector<event_t> history;
			bool scheduled = false;
			bool invalid = false;

			~state_t ()
			{
				if(queue)
					dispatch_release(queue);
			}

			void add_watches (std::string const& dir)
			{
				std::vector<std::string> folders(1, dir);
				while(!folders.empty() && watches.size() < kMaxWatches)
				{
					std::string folder = folders.back();
					folders.pop_back();

					struct stat buf;
					if(lstat(folder.c_str(), &buf) != 0 || !S_ISDIR(buf.st_mode) || buf.st_dev != device)
						continue;

					int wd = inotify_add_watch(fd, folder.c_str(), kMask);
					if(wd == -1)
						continue;
					watches[wd] = folder;

					if(DIR* d = opendir(folder.c_str()))
					{
						while(struct dirent* entry = readdir(d))
						{
							if(strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0)
								continue;
							if(entry->d_type == DT_DIR || entry->d_type == DT_UNKNOWN)
								folders.push_back(path::join(folder, entry->d_name));
						}
						closedir(d);
					}
				}
			}

			// Called on queue when inotify has events.
			void read_events ()
			{
				alignas(struct inotify_event) char buffer[16 * 1024];
				std::lock_guard<std::mutex> lock(mutex);
				ssize_t len;
				while((len = read(fd, buffer, sizeof(buffer))) > 0)
				{
					for(char* ptr = buffer; ptr < buffer + len; )
					{
						struct inotify_event const* event = (struct inotify_event const*)ptr;
						ptr += sizeof(struct inotify_event) + event->len;

						if(event->mask & IN_Q_OVERFLOW)
						{
							pending[root] |= kFSEventStreamEventFlagMustScanSubDirs;
							continue;
						}

						auto it = watches.find(event->wd);
						if(it == watches.end())
							continue;
						std::string const folder = it->second;

						if(event->mask & IN_IGNORED)
						{
							watches.erase(it);
							continue;
						}

						FSEventStreamEventFlags flags = 0;
						if((event->mask & IN_ISDIR) && (event->mask & (IN_CREATE|IN_MOVED_TO)) && event->len)
						{
							add_watches(path::join(folder, event->name));
							flags |= kFSEventStreamEventFlagMustScanSubDirs;
						}

						if(event->mask & (IN_DELETE_SELF|IN_MOVE_SELF))
								pending[folder == root ? root : path::parent(folder)] |= flags;
						else	pending[folder] |= flags;
					}
				}

				if(!pending.empty() && !scheduled)
				{
					scheduled = true;
					auto state = shared_from_this();
					dispatch_after(dispatch_time(DISPATCH_TIME_NOW, int64_t(latency * NSEC_PER_SEC)), queue, ^{
						state->deliver_pending();
					});
				}
			}

			std::vector<event_t> take_pending ()
			{
				std::vector<event_t> events;
				events.swap(history);
				for(auto const& pair : pending)
					events.push_back({ pair.first + "/", pair.second, ++event_counter() });
				pending.clear();
				scheduled = false;
				return events;
			}

			void deliver_pending ()
			{
				std::vector<event_t> events;
				{
					std::lock_guard<std::mutex> lock(mutex);
					events = take_pending();
				}
				if(events.empty())
					return;

				auto state = shared_from_this();
				dispatch_async(dispatch_get_main_queue(), ^{
					state->call(events);
				});
			}

			// Called on the main queue.
			void call (std::vector<event_t> const& events)
			{
				{
					std::lock_guard<std::mutex> lock(mutex);
					if(invalid)
						return;
				}

				std::vector<char const*> paths;
				std::vector<FSEventStreamEventFlags> flags;
				std::vector<FSEventStreamEventId> ids;
				for(auto const& event : events)
				{
					paths.push_back(event.path.c_str());
					flags.push_back(event.flags);
					ids.push_back(event.id);
				}
				callback(stream, info, events.size(), paths.data(), flags.data(), ids.data());
			}
		};

		inotify_stream_t (FSEventStreamCallback callback, void* info, std::string const& root, FSEventStreamEventId sinceWhen, double latency)
		{
			_state = std::make_shared<state_t>();
			_state->callback = callback;
			_state->info     = info;
			_state->stream   = this;
			_state->root     = root;
			_state->latency  = latency;
			_history         = sinceWhen != kFSEventStreamEventIdSinceNow;

			struct stat buf;
			if(stat(root.c_str(), &buf) == 0)
				_state->device = buf.st_dev;
			_state->fd = inotify_init1(IN_NONBLOCK|IN_CLOEXEC);
		}

		bool is_valid () const { return _state->fd != -1; }

		void start ()
		{
			auto state = _state;
			std::lock_guard<std::mutex> lock(state->mutex);
			state->add_watches(state->root);
			if(_history)
			{
				state->history.push_back({ state->root + "/", kFSEventStreamEventFlagMustScanSubDirs, ++event_counter() });
				state->history.push_back({ "", kFSEventStreamEventFlagHistoryDone, FSEventsGetCurrentEventId() });
				_history = false;
			}

			state->queue  = dispatch_queue_create("org.textmate.fs-events", DISPATCH_QUEUE_SERIAL);
			state->source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, state->fd, 0, state->queue);
			dispatch_source_set_event_handler(state->source, ^{ state->read_events(); });
			dispatch_resume(state->source);
		}

		// Delivers what has happened, the history first, before returning.
		void flush_sync ()
		{
			std::vector<event_t> events;
			{
				std::lock_guard<std::mutex> lock(_state->mutex);
				events = _state->take_pending();
			}
			if(!events.empty())
				_state->call(events);
		}

		void invalidate ()
		{
			auto state = _state;
			{
				std::lock_guard<std::mutex> lock(state->mutex);
				state->invalid = true;
			}
			if(state->source)
			{
				// Blocks still queued hold the state, which they find invalid.
				dispatch_source_t source = state->source;
				dispatch_source_set_cancel_handler(source, ^{
					close(state->fd);
					dispatch_release(source);
				});
				dispatch_source_cancel(source);
				state->source = nullptr;
			}
			else if(state->fd != -1)
			{
				close(state->fd);
			}
			_state.reset();
		}

	private:
		std::shared_ptr<state_t> _state;
		bool _history;
	};

	static FSEventStreamRef FSEventStreamCreate (CFAllocatorRef, FSEventStreamCallback callback, FSEventStreamContext* context, CFArrayRef pathsToWatch, FSEventStreamEventId sinceWhen, CFTimeInterval latency, FSEventStreamEventFlags)
	{
		std::string root = cf::to_s((CFStringRef)CFArrayGetValueAtIndex(pathsToWatch, 0));
		auto stream = new inotify_stream_t(callback, context->info, root, sinceWhen, latency);
		if(stream->is_valid())
			return stream;
		stream->invalidate();
		delete stream;
		return nullptr;
	}

	// Events come on the main queue, which is the main thread's run loop.
	static void FSEventStreamScheduleWithRunLoop (FSEventStreamRef, CFRunLoopRef, CFStringRef) { }
	static void FSEventStreamStart (FSEventStreamRef stream)     { stream->start(); }
	static void FSEventStreamFlushSync (FSEventStreamRef stream) { stream->flush_sync(); }
	static void FSEventStreamStop (FSEventStreamRef)             { }
	static void FSEventStreamInvalidate (FSEventStreamRef stream) { stream->invalidate(); }
	static void FSEventStreamRelease (FSEventStreamRef stream)   { delete stream; }
}
#endif

namespace
{
	bool operator== (timespec const& lhs, timespec const& rhs)
	{
		return lhs.tv_sec == rhs.tv_sec && lhs.tv_nsec == rhs.tv_nsec;
	}

	struct file_info_t
	{
		file_info_t (std::string const& path) : _path(path), _exists(false)
		{
			struct stat buf;
			if(lstat(path.c_str(), &buf) == 0)
			{
				_exists    = true;
				_mode      = buf.st_mode;
				_mtimespec = buf.st_mtimespec;
				_ctimespec = buf.st_ctimespec;
			}
		}

		std::string const& path () const               { return _path; }
		bool exists () const                           { return _exists; }
		bool is_directory () const                     { return _exists && S_ISDIR(_mode); }
		bool operator!= (file_info_t const& rhs) const { return !(*this == rhs); }

		bool operator== (file_info_t const& rhs) const
		{
			return _path == rhs._path && (_exists ? rhs._exists && _mode == rhs._mode && _mtimespec == rhs._mtimespec && _ctimespec == rhs._ctimespec : !rhs._exists);
		}

	private:
		std::string _path;
		bool _exists;
		mode_t _mode;
		timespec _mtimespec; // { tv_sec, tv_nsec }
		timespec _ctimespec;
	};

	static std::string real_path (std::string const& path)
	{
		if(char* tmp = realpath(path.c_str(), nullptr))
		{
			std::string str = tmp;
			free(tmp);
			return str;
		}
		return path;
	}

	struct events_t
	{
		struct stream_t
		{
			stream_t (std::string const& path, fs::event_callback_t* calback, uint64_t eventId, CFTimeInterval latency) : _requested(path), _observed(real_path(path)), _callback(calback), _event_id(eventId), _replay(false)
			{
				_requestedExists = true;

				while(!_observed.is_directory() && _observed.path() != "/")
				{
					_observed = file_info_t(path::parent(_observed.path()));
					_requestedExists = false;
				}

				FSEventStreamContext contextInfo = { 0, this, nullptr, nullptr, nullptr };
				if(!(_stream = FSEventStreamCreate(kCFAllocatorDefault, &events_t::callback, &contextInfo, cf::wrap(std::vector<std::string>(1, _observed.path())), eventId, latency, kFSEventStreamCreateFlagNone)))
					os_log_error(OS_LOG_DEFAULT, "Can’t observe ‘%{public}s’", path.c_str());

				_event_id = FSEventsGetCurrentEventId();
			}

			~stream_t ()
			{
				if(!_stream)
					return;

				FSEventStreamStop(_stream);
				FSEventStreamInvalidate(_stream);
				FSEventStreamRelease(_stream);
			}

			void set_replaying_history (bool flag, std::string const& observedPath, uint64_t eventId)
			{
				if(flag != _replay)
				{
					_replay = flag;
					_event_id = std::max(eventId, _event_id);
					_callback->set_replaying_history(flag, observedPath, flag ? eventId : _event_id);
				}
			}

			explicit operator bool () const    { return _stream; }
			operator FSEventStreamRef () const { return _stream; }

			FSEventStreamRef _stream;
			file_info_t _requested;
			file_info_t _observed;
			fs::event_callback_t* _callback;
			uint64_t _event_id;
			bool _replay;
			bool _requestedExists;
		};

		typedef std::shared_ptr<stream_t> stream_ptr;
		std::vector<stream_ptr> streams;
		std::mutex streams_mutex;

		void watch (std::string const& path, fs::event_callback_t* cb, uint64_t eventId, CFTimeInterval latency)
		{
			auto stream = std::make_shared<stream_t>(path, cb, eventId, latency);

			streams_mutex.lock();
			streams.push_back(stream);
			streams_mutex.unlock();

			ASSERT(*stream);
			if(*stream)
			{
				FSEventStreamScheduleWithRunLoop(*stream, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
				stream->set_replaying_history(eventId != kFSEventStreamEventIdSinceNow, path, eventId);
				FSEventStreamStart(*stream);
				FSEventStreamFlushSync(*stream);
			}
		}

		void unwatch (std::string const& path, fs::event_callback_t* cb)
		{
			std::lock_guard<std::mutex> lock(streams_mutex);
			iterate(stream, streams)
			{
				if((*stream)->_requested.path() == path && (*stream)->_callback == cb)
					return (void)streams.erase(stream);
			}
			os_log_error(OS_LOG_DEFAULT, "Not watching ‘%{public}s’", path.c_str());
		}

		static void callback (ConstFSEventStreamRef streamRef, void* clientCallBackInfo, size_t numEvents, void* eventPaths, FSEventStreamEventFlags const eventFlags[], FSEventStreamEventId const eventIds[])
		{
			stream_t& stream = *static_cast<stream_t*>(clientCallBackInfo);
			uint64_t lastEventId = 0;
			for(size_t i = 0; i < numEvents; ++i)
			{
				std::string path = ((char const* const*)eventPaths)[i];
				std::string const& requestedPath = stream._requested.path();

				if(stream._requestedExists && requestedPath != stream._observed.path())
					path = path::join(requestedPath, path::relative_to(path, stream._observed.path()));

				if(path.size() > 1 && path.back() == '/')
					path.erase(path.size()-1, 1);

				if(eventFlags[i] & kFSEventStreamEventFlagHistoryDone)
				{
					ASSERT(stream._replay);
					stream.set_replaying_history(false, requestedPath, eventIds[i]);
				}
				else
				{
					if(!stream._requested.exists()) // check if it has been created
					{
						std::string const parentPath = path::parent(requestedPath);
						if(path.compare(0, parentPath.size(), parentPath) == 0)
						{
							stream._requested = file_info_t(requestedPath);
							if(stream._requested.exists())
							{
								if(!stream._requested.is_directory())
									stream._callback->did_change(requestedPath, requestedPath, eventIds[i], eventFlags[i] & kFSEventStreamEventFlagMustScanSubDirs);
								else if(path.compare(0, requestedPath.size(), requestedPath) == 0)
									stream._callback->did_change(path, requestedPath, eventIds[i], eventFlags[i] & kFSEventStreamEventFlagMustScanSubDirs);
							}
						}
					}
					else if(!stream._requested.is_directory()) // check if file was modified
					{
						if(path == path::parent(requestedPath))
						{
							file_info_t newInfo(requestedPath);
							if(stream._requested != newInfo)
							{
								stream._requested = newInfo;
								stream._callback->did_change(requestedPath, requestedPath, eventIds[i], eventFlags[i] & kFSEventStreamEventFlagMustScanSubDirs);
							}
							else
							{
								// fprintf(stderr, "file not changed: %s\n", requestedPath.c_str());
							}
						}
						else
						{
							// fprintf(stderr, "skipping %s (watching %s, requested %s)\n", path.c_str(), stream._observed.path().c_str(), requestedPath.c_str());
						}
					}
					else if(path.compare(0, requestedPath.size(), requestedPath) == 0) // make sure the event is in our observed directory
					{
						stream._callback->did_change(path, requestedPath, eventIds[i], eventFlags[i] & kFSEventStreamEventFlagMustScanSubDirs);
					}
					else
					{
						// this happens if we setup observing for a non-existing directory which is later created
						// fprintf(stderr, "skipping %s (watching %s, requested %s)\n", path.c_str(), stream._observed.path().c_str(), requestedPath.c_str());
					}

					lastEventId = eventIds[i];
				}
			}

			if(!stream._replay && lastEventId)
				stream._event_id = lastEventId;
		}
	};
}

namespace fs
{
	static events_t& events ()
	{
		static events_t events;
		return events;
	}

	void watch (std::string const& path, event_callback_t* callback, uint64_t eventId, CFTimeInterval latency)
	{
		events().watch(path, callback, eventId, latency);
	}

	void unwatch (std::string const& path, event_callback_t* callback)
	{
		events().unwatch(path, callback);
	}

} /* fs */
