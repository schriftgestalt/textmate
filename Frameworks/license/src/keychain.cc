#include "keychain.h"
#include <text/src/my_ctype.h>
#include <text/src/format.h>
#include <cf/src/cf.h>
#include <oak/debug.h>

#if defined(GNUSTEP)
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

// Linux has no keychain everyone has, so the licenses are kept in files
// only the user can read, in $XDG_DATA_HOME/TextMate/Licenses: one file for
// each owner, named by the owner’s name in hexadecimal.

namespace
{
	std::string licenses_folder (bool create)
	{
		char const* dataHome = getenv("XDG_DATA_HOME");
		char const* home     = getenv("HOME");
		std::string folder;
		if(dataHome && *dataHome)
			folder = dataHome;
		else if(home && *home)
			folder = std::string(home) + "/.local/share";
		else
			return NULL_STR;

		if(create)
		{
			for(std::string const& part : { std::string("/TextMate"), std::string("/Licenses") })
			{
				mkdir(folder.c_str(), 0700);
				folder += part;
			}
			mkdir(folder.c_str(), 0700);
			return folder;
		}
		return folder + "/TextMate/Licenses";
	}

	std::string hex_name (std::string const& owner)
	{
		static char const digits[] = "0123456789abcdef";
		std::string res;
		for(unsigned char ch : owner)
		{
			res += digits[ch >> 4];
			res += digits[ch & 0xf];
		}
		return res;
	}

	bool owner_from_hex_name (std::string const& name, std::string& owner)
	{
		if(name.empty() || name.size() % 2)
			return false;
		owner.clear();
		for(size_t i = 0; i < name.size(); i += 2)
		{
			int hi = isxdigit(name[i]) ? digittoint(name[i]) : -1;
			int lo = isxdigit(name[i+1]) ? digittoint(name[i+1]) : -1;
			if(hi < 0 || lo < 0)
				return false;
			owner += char(hi << 4 | lo);
		}
		return true;
	}
}

namespace license
{
	std::string find (std::string const& key)
	{
		std::string const folder = licenses_folder(false);
		if(folder == NULL_STR)
			return NULL_STR;

		std::string res = NULL_STR;
		int fd = open((folder + "/" + hex_name(key)).c_str(), O_RDONLY|O_CLOEXEC);
		if(fd != -1)
		{
			res = "";
			char buf[1024];
			ssize_t len;
			while((len = read(fd, buf, sizeof(buf))) > 0)
				res.append(buf, len);
			close(fd);
		}
		return res;
	}

	std::vector<std::string> find_all ()
	{
		std::vector<std::string> res;
		std::string const folder = licenses_folder(false);
		if(DIR* dir = folder == NULL_STR ? nullptr : opendir(folder.c_str()))
		{
			std::string owner;
			while(struct dirent* entry = readdir(dir))
			{
				if(owner_from_hex_name(entry->d_name, owner))
					res.push_back(owner);
			}
			closedir(dir);
		}
		std::sort(res.begin(), res.end(), text::less_t());
		return res;
	}

	bool add (std::string const& key, std::string const& data, std::string* error)
	{
		std::string dummy;
		std::string& err = error ? *error : dummy;

		std::string const folder = licenses_folder(true);
		if(folder == NULL_STR)
		{
			err = "There is no home folder to keep the license in.";
			return false;
		}

		std::string const path = folder + "/" + hex_name(key);
		std::string const temp = path + ".tmp";
		int fd = open(temp.c_str(), O_WRONLY|O_CREAT|O_TRUNC|O_CLOEXEC, 0600);
		if(fd == -1)
		{
			err = text::format("open(\"%s\"): %s", temp.c_str(), strerror(errno));
			return false;
		}
		bool res = write(fd, data.data(), data.size()) == ssize_t(data.size());
		res = close(fd) == 0 && res;
		if(res && rename(temp.c_str(), path.c_str()) == 0)
			return true;
		err = text::format("Writing “%s”: %s", path.c_str(), strerror(errno));
		unlink(temp.c_str());
		return false;
	}

} /* license */
#else

static std::string error_keychain (char const* prefix, OSStatus status)
{
	CFStringRef message = SecCopyErrorMessageString(status, nullptr);
	std::string const res = text::format("%s: %s", prefix, cf::to_s(message).c_str());
	CFRelease(message);
	return res;
}

static void perror_keychain (char const* prefix, OSStatus status)
{
	os_log_error(OS_LOG_DEFAULT, "%{public}s", error_keychain(prefix, status).c_str());
}

namespace license
{
	std::string find (std::string const& key)
	{
		std::string res = NULL_STR;

		auto const cfAccount = cf::wrap(key);

		CFTypeRef keys[] = { kSecReturnData, kSecClass,                kSecAttrService,   kSecAttrDescription,  kSecAttrAccount };
		CFTypeRef vals[] = { kCFBooleanTrue, kSecClassGenericPassword, CFSTR("TextMate"), CFSTR("license key"), cfAccount       };

		if(CFDictionaryRef query = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, sizeofA(keys), &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks))
		{
			CFDataRef data = nullptr;
			OSStatus err = SecItemCopyMatching(query, (CFTypeRef*)&data);
			if(err == errSecSuccess)
			{
				UInt8 const* bytes = CFDataGetBytePtr(data);
				res = std::string(bytes, bytes + CFDataGetLength(data));

				CFRelease(data);
			}
			else
			{
				perror_keychain("find: SecItemCopyMatching", err);
			}
			CFRelease(query);
		}
		return res;
	}

	std::vector<std::string> find_all ()
	{
		std::vector<std::string> res;

		CFTypeRef keys[] = { kSecMatchLimit,    kSecReturnRef,  kSecClass,                kSecAttrService,   kSecAttrDescription  };
		CFTypeRef vals[] = { kSecMatchLimitAll, kCFBooleanTrue, kSecClassGenericPassword, CFSTR("TextMate"), CFSTR("license key") };

		if(CFDictionaryRef query = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, sizeofA(keys), &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks))
		{
			CFArrayRef results = nullptr;

			OSStatus err = SecItemCopyMatching(query, (CFTypeRef*)&results);
			if(err == errSecSuccess)
			{
				for(CFIndex i = 0; i < CFArrayGetCount(results); ++i)
				{
					if(SecKeychainItemRef item = (SecKeychainItemRef)CFArrayGetValueAtIndex(results, i))
					{
						UInt32 tag    = kSecAccountItemAttr;
						UInt32 format = CSSM_DB_ATTRIBUTE_FORMAT_STRING;
						SecKeychainAttributeInfo info = { 1, &tag, &format };

						SecKeychainAttributeList* authAttrList = nullptr;
						err = SecKeychainItemCopyAttributesAndData(item, &info, nullptr, &authAttrList, nullptr, nullptr);
						if(err == noErr)
						{
							res.emplace_back((char const*)authAttrList->attr->data, ((char const*)authAttrList->attr->data) + authAttrList->attr->length);
							SecKeychainItemFreeAttributesAndData(authAttrList, nullptr);
						}
						else
						{
							perror_keychain("SecKeychainItemCopyAttributesAndData", err);
						}
					}
				}
				CFRelease(results);
			}
			else
			{
				perror_keychain("find_all: SecItemCopyMatching", err);
			}
			CFRelease(query);
		}

		std::sort(res.begin(), res.end(), text::less_t());
		return res;
	}

	bool add (std::string const& key, std::string const& data, std::string* error)
	{
		std::string dummy;
		std::string& err = error ? *error : dummy;

		bool res = false;
		if(CFDataRef cfData = CFDataCreateWithBytesNoCopy(kCFAllocatorDefault, (const UInt8*)data.data(), data.size(), kCFAllocatorNull))
		{
			auto const cfKey = cf::wrap(key);
			CFTypeRef keys[] = { kSecClass,                kSecAttrService,   kSecAttrDescription,  kSecAttrLabel,             kSecAttrComment,                kSecAttrAccount, kSecValueData };
			CFTypeRef vals[] = { kSecClassGenericPassword, CFSTR("TextMate"), CFSTR("license key"), CFSTR("TextMate license"), CFSTR("Keep prying eyes away"), cfKey,           cfData        };

			if(CFDictionaryRef createDict = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, sizeofA(keys), &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks))
			{
				OSStatus status = SecItemAdd(createDict, nullptr);
				if(status == noErr)
				{
					res = true;
				}
				else if(status == errKCDuplicateItem)
				{
					CFTypeRef queryKeys[] = { kSecClass,                kSecAttrService,   kSecAttrDescription,  kSecAttrAccount };
					CFTypeRef queryVals[] = { kSecClassGenericPassword, CFSTR("TextMate"), CFSTR("license key"), cfKey           };
					if(CFDictionaryRef queryDict = CFDictionaryCreate(kCFAllocatorDefault, queryKeys, queryVals, sizeofA(queryKeys), &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks))
					{
						CFTypeRef updateKeys[] = { kSecValueData };
						CFTypeRef updateVals[] = { cfData        };
						if(CFDictionaryRef updateDict = CFDictionaryCreate(kCFAllocatorDefault, updateKeys, updateVals, sizeofA(updateKeys), &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks))
						{
							status = SecItemUpdate(queryDict, updateDict);
							if(status == noErr)
									res = true;
							else	err = error_keychain("SecItemUpdate", status);
							CFRelease(updateDict);
						}
						CFRelease(queryDict);
					}
				}
				else
				{
					err = error_keychain("SecItemAdd", status);
				}

				CFRelease(createDict);
			}
			CFRelease(cfData);
		}
		return res;
	}

} /* license */
#endif
