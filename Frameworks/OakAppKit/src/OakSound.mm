#import "OakSound.h"
#import <io/src/path.h>

#if defined(GNUSTEP)
// The desktop’s sounds, from the freedesktop sound theme.
void OakPlayUISound (OakSoundIdentifier aSound)
{
	static NSDictionary<NSNumber*, NSString*>* const names = @{
		@(OakSoundDidTrashItemUISound):         @"trash-empty",
		@(OakSoundDidMoveItemUISound):          @"device-added",
		@(OakSoundDidCompleteSomethingUISound): @"complete",
		@(OakSoundDidBeginRecordingUISound):    @"service-login",
		@(OakSoundDidEndRecordingUISound):      @"service-logout",
	};
	static NSMutableDictionary<NSNumber*, NSSound*>* sounds = [NSMutableDictionary dictionary];

	NSSound* sound = sounds[@(aSound)];
	if(!sound)
	{
		NSString* path = [NSString stringWithFormat:@"/usr/share/sounds/freedesktop/stereo/%@.oga", names[@(aSound)]];
		if(!(sound = [[NSSound alloc] initWithContentsOfFile:path byReference:YES]))
			return;
		sounds[@(aSound)] = sound;
	}
	[sound stop];
	[sound play];
}
#else
void OakPlayUISound (OakSoundIdentifier aSound)
{
	struct sound_info_t
	{
		OakSoundIdentifier name;
		std::string path;
		bool initialized;
		SystemSoundID sound;
	};

	static sound_info_t sounds[] =
	{
		{ OakSoundDidTrashItemUISound,         "dock/drag to trash.aif"   },
		{ OakSoundDidMoveItemUISound,          "system/Volume Mount.aif"  },
		{ OakSoundDidCompleteSomethingUISound, "system/burn complete.aif" },
		{ OakSoundDidBeginRecordingUISound,    "system/begin_record.caf"  },
		{ OakSoundDidEndRecordingUISound,      "system/end_record.caf"    }
	};

	for(auto sound : sounds)
	{
		if(sound.name == aSound)
		{
			if(!sound.initialized)
			{
				std::string const path_10_6 = path::join("/System/Library/Components/CoreAudio.component/Contents/Resources/SystemSounds", sound.path);
				std::string const path_10_7 = path::join("/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds", sound.path);
				std::string const path = path::exists(path_10_7) ? path_10_7 : path_10_6;

				if(CFURLRef url = CFURLCreateFromFileSystemRepresentation(kCFAllocatorDefault, (UInt8 const*)path.data(), path.size(), false))
				{
					AudioServicesCreateSystemSoundID(url, &sound.sound);
					sound.initialized = true;
					CFRelease(url);
				}
			}

			if(sound.sound)
				AudioServicesPlaySystemSound(sound.sound);

			break;
		}
	}
}
#endif
