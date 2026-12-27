#ifndef COMPAT_H_RD1Z6YZA
#define COMPAT_H_RD1Z6YZA

#if defined(GNUSTEP)
#include <sys/utsname.h>

// Linux has no Authorization Services. These stand-ins never authorize, so
// nothing is run with privileges.
typedef struct AuthorizationOpaqueRef* AuthorizationRef;
typedef UInt32 AuthorizationFlags;
enum : OSStatus { errAuthorizationSuccess = 0, errAuthorizationDenied = -60005 };
enum : AuthorizationFlags { kAuthorizationFlagDefaults = 0 };
#define kAuthorizationEmptyEnvironment nullptr

inline OSStatus AuthorizationCreate (void const*, void const*, AuthorizationFlags, AuthorizationRef* authorization)
{
	*authorization = nullptr;
	return errAuthorizationDenied;
}

inline OSStatus AuthorizationFree (AuthorizationRef, AuthorizationFlags)
{
	return errAuthorizationSuccess;
}

namespace oak
{
	// The version of the Linux kernel.
	inline size_t os_version (size_t index)
	{
		size_t version[3] = { 0, 0, 0 };
		struct utsname name;
		if(uname(&name) == 0)
			sscanf(name.release, "%zu.%zu.%zu", &version[0], &version[1], &version[2]);
		return version[index];
	}

	inline size_t os_major () { return os_version(0); }
	inline size_t os_minor () { return os_version(1); }
	inline size_t os_patch () { return os_version(2); }

	template <typename T>
	inline OSStatus execute_with_privileges (T const& authorization, std::string const& pathToTool, AuthorizationFlags options, char* const* arguments, FILE** communicationsPipe)
	{
		return errAuthorizationDenied;
	}
} /* oak */
#else
namespace oak
{
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
	inline size_t get_gestalt (OSType selector)
	{
		SInt32 res;
		return Gestalt(selector, &res) == noErr ? res : 0;
	}

	inline size_t os_major () { return get_gestalt(gestaltSystemVersionMajor); }
	inline size_t os_minor () { return get_gestalt(gestaltSystemVersionMinor); }
	inline size_t os_patch () { return get_gestalt(gestaltSystemVersionBugFix); }

	inline OSStatus execute_with_privileges (AuthorizationRef authorization, std::string const& pathToTool, AuthorizationFlags options, char* const* arguments, FILE** communicationsPipe)
	{
		return AuthorizationExecuteWithPrivileges(authorization, pathToTool.c_str(), options, arguments, communicationsPipe);
	}
#pragma clang diagnostic pop
} /* oak */
#endif

#endif /* end of include guard: COMPAT_H_RD1Z6YZA */
