#ifndef TRACK_PATHS_H_38DE4GVD
#define TRACK_PATHS_H_38DE4GVD

#include <io/src/path.h>
#if defined(GNUSTEP)
#include <sys/inotify.h>
#endif

struct track_paths_t
{
	track_paths_t () { };
	track_paths_t (track_paths_t const& rhs) = delete;
	track_paths_t& operator= (track_paths_t const& rhs) = delete;

	void add (std::string const& path)
	{
		bool exists = true;
		int fd = open_file(path, &exists);
		if(fd != -1)
		{
			_open_files.emplace(path, std::make_pair(fd, exists));
			_track_fds.watch(fd);
		}
	}

	void remove (std::string const& path)
	{
		auto it = _open_files.find(path);
		if(it != _open_files.end())
		{
			_track_fds.unwatch(it->second.first);
			_open_files.erase(it);
		}
	}

	bool is_changed (std::string const& path)
	{
		bool res = false;
		auto it = _open_files.find(path);
		if(it != _open_files.end())
		{
			if(_track_fds.is_changed(it->second.first))
			{
				_track_fds.unwatch(it->second.first);

				bool didExist = it->second.second, exists = true;
				it->second.first = open_file(path, &exists);
				it->second.second = exists;
				_track_fds.watch(it->second.first);

				res = didExist || exists;
			}
		}
		else
		{
			add(path);
			res = true;
		}
		return res;
	}

private:
#if defined(GNUSTEP)
	// Linux's libdispatch has no vnode sources: watch what each descriptor
	// has open with inotify, through its /proc/self/fd link.
	struct track_fds_t
	{
		track_fds_t ()
		{
			_state = std::make_shared<state_t>();
			_state->fd = inotify_init1(IN_NONBLOCK|IN_CLOEXEC);
			if(_state->fd == -1)
				return;

			auto state = _state;
			_source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, state->fd, 0, dispatch_get_main_queue());
			dispatch_source_set_event_handler(_source, ^{ state->read_events(); });
			dispatch_source_set_cancel_handler(_source, ^{ close(state->fd); });
			dispatch_resume(_source);
		}

		~track_fds_t ()
		{
			for(auto const& pair : _state->records)
				close(pair.first);
			if(_source)
			{
				dispatch_source_cancel(_source);
				dispatch_release(_source);
			}
		}

		void watch (int fd)
		{
			if(fd == -1)
				return;

			std::string const link = "/proc/self/fd/" + std::to_string(fd);
			int wd = _state->fd == -1 ? -1 : inotify_add_watch(_state->fd, link.c_str(), IN_MODIFY|IN_ATTRIB|IN_CLOSE_WRITE|IN_MOVE_SELF|IN_DELETE_SELF|IN_CREATE|IN_DELETE|IN_MOVED_FROM|IN_MOVED_TO);
			_state->records[fd] = { wd, false };
		}

		void unwatch (int fd)
		{
			auto it = _state->records.find(fd);
			if(it == _state->records.end())
				return;

			int wd = it->second.wd;
			_state->records.erase(it);
			close(fd);

			// Descriptors of the same file share their watch.
			bool shared = false;
			for(auto const& pair : _state->records)
				shared = shared || pair.second.wd == wd;
			if(wd != -1 && !shared)
				inotify_rm_watch(_state->fd, wd);
		}

		bool is_changed (int fd)
		{
			auto it = _state->records.find(fd);
			return it != _state->records.end() && it->second.changed;
		}

	private:
		struct record_t
		{
			int wd;
			bool changed;
		};

		struct state_t
		{
			int fd = -1;
			std::map<int, record_t> records;

			void read_events ()
			{
				alignas(struct inotify_event) char buffer[4096];
				ssize_t len;
				while((len = read(fd, buffer, sizeof(buffer))) > 0)
				{
					for(char* ptr = buffer; ptr < buffer + len; )
					{
						struct inotify_event const* event = (struct inotify_event const*)ptr;
						ptr += sizeof(struct inotify_event) + event->len;
						for(auto& pair : records)
						{
							if(pair.second.wd == event->wd || (event->mask & IN_Q_OVERFLOW))
								pair.second.changed = true;
						}
					}
				}
			}
		};

		std::shared_ptr<state_t> _state;
		dispatch_source_t _source = nullptr;
	};
#else
	struct track_fds_t
	{
		~track_fds_t ()
		{
			for(auto pair : _records)
			{
				dispatch_source_cancel(pair.second->source);
				dispatch_release(pair.second->source);
			}

			_records.clear();
		}

		void watch (int fd)
		{
			dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, fd, DISPATCH_VNODE_DELETE|DISPATCH_VNODE_WRITE|DISPATCH_VNODE_EXTEND|DISPATCH_VNODE_RENAME|DISPATCH_VNODE_REVOKE, dispatch_get_main_queue());
			dispatch_source_set_cancel_handler(source, ^{
				close(fd);
			});

			auto record = std::make_shared<record_t>(source);
			dispatch_source_set_event_handler(source, ^{
				record->changed = true;
			});

			_records.emplace(fd, record);
			dispatch_resume(source);
		}

		void unwatch (int fd)
		{
			auto pair = _records.find(fd);
			if(pair != _records.end())
			{
				dispatch_source_cancel(pair->second->source);
				dispatch_release(pair->second->source);
				_records.erase(pair);
			}
		}

		bool is_changed (int fd)
		{
			auto pair = _records.find(fd);
			return pair != _records.end() && pair->second->changed;
		}

	private:
		struct record_t
		{
			record_t (dispatch_source_t source) : source(source) { }
			dispatch_source_t source;
			bool changed = false;
		};

		typedef std::shared_ptr<record_t> record_ptr;
		std::map<int, record_ptr> _records;
	};
#endif

	static int open_file (std::string const& path, bool* exists)
	{
#if defined(GNUSTEP)
		int fd = open(path.c_str(), O_PATH|O_CLOEXEC, 0); // only for watching
#else
		int fd = open(path.c_str(), O_EVTONLY|O_CLOEXEC, 0);
#endif
		if(fd == -1 && errno == ENOENT)
		{
			*exists = false;
			return open_file(path::parent(path), exists);
		}
		return fd;
	}

	track_fds_t _track_fds;
	std::map<std::string, std::pair<int, bool>> _open_files;
};

#endif /* end of include guard: TRACK_PATHS_H_38DE4GVD */
