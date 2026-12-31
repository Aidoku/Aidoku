# Syncs macos-excluded.txt (paths relative to Aidoku/) into the app target's
# platformFiltersByRelativePath so those files compile only for iOS/Catalyst.
# TODO(macOS-port): shrink macos-excluded.txt as files gain macOS support.
import sys, re
import os
root=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
p=os.path.join(root,'Aidoku.xcodeproj/project.pbxproj')
paths=sorted(set(l.strip() for l in open(os.path.join(root,'macos-excluded.txt') if len(sys.argv)<2 else sys.argv[1]) if l.strip() and not l.startswith('#')))
s=open(p).read()
start=s.index('FB77CE44303A838C00DF3DA3 /* PBXFileSystemSynchronizedBuildFileExceptionSet */ = {')
end=s.index('};',s.index('target = FB1B4834277CE1920056D02C',start))+2
block=s[start:end]
block=re.sub(r'\t\t\tplatformFiltersByRelativePath = \{.*?\n\t\t\t\};\n','',block,flags=re.S)
entries=''.join(f'\t\t\t\t"{x}" = (\n\t\t\t\t\tios,\n\t\t\t\t\tmaccatalyst,\n\t\t\t\t);\n' for x in paths)
pf=f'\t\t\tplatformFiltersByRelativePath = {{\n{entries}\t\t\t}};\n' if paths else ''
block=block.replace('\t\t\ttarget = ',pf+'\t\t\ttarget = ')
s=s[:start]+block+s[end:]
open(p,'w').write(s)
print(len(paths),'filtered')
