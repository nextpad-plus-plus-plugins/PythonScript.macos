#include "stdafx.h"

#include "ConfigFile.h"
#include "WcharMbcsConverter.h"

ConfigFile* ConfigFile::s_instance;

ConfigFile* ConfigFile::create(const TCHAR *configDir, const TCHAR *pluginDir, HINSTANCE hInst)
{
	ConfigFile::s_instance = new ConfigFile(configDir, pluginDir, hInst);
	return ConfigFile::s_instance;
}


ConfigFile::ConfigFile(const TCHAR *configDir, const TCHAR *pluginDir, HINSTANCE hInst)
	:	m_hInst (hInst),
		m_configFilename(configDir),
		m_pluginDir(pluginDir),
		m_machineScriptsDir(pluginDir),
		m_userScriptsDir(configDir),
		m_configDir(configDir)
{
	m_configFilename.append(_T("/PythonScriptStartup.cnf"));

	m_machineScriptsDir.append(_T("/PythonScript/scripts"));
	m_userScriptsDir.append(_T("/PythonScript/scripts"));

	initSettings();
	readConfig();
}


ConfigFile::~ConfigFile()
{
	m_hInst = NULL;
	// TODO: Clean up
	// DeleteImage
	//

}

void ConfigFile::initSettings()
{
	setSetting(_T("ADDEXTRALINETOOUTPUT"), _T("0"));
	setSetting(_T("COLORIZEOUTPUT"), _T("-1"));
	setSetting(_T("OPENCONSOLEONERROR"), _T("1"));
	setSetting(_T("DISABLEPOPUPWARNING"), _T("0"));
	setSetting(_T("PREFERINSTALLEDPYTHON"), _T("0"));
	setSetting(_T("STARTUP"), _T("LAZY"));
	setSetting(_T("CUSTOMCONSOLEERRORCOLOR"), _T("-1"));
}

void ConfigFile::readConfig()
{
	//just char(UTF8) as TCHAR is not working as expected, because stream is converted to char implicitly
	//see also https://www.codeproject.com/Articles/38242/Reading-UTF-with-C-streams
	// macOS: records are TAB-separated ("ITEM\t<path>") because '/' — the
	// Windows field separator — appears in every POSIX path. The file is
	// platform-local, so there is no cross-format concern.
	std::ifstream startupFile(m_configFilename.c_str());

	char buffer[1024];

	while (startupFile.good())
	{
		tstring scriptFullPath = _T("");
		startupFile.getline(buffer, sizeof(buffer));
		char *context = nullptr;
		char *element = strtok_r(buffer, "\t", &context);
		if (element)
		{
			// Menu item
			if (0 == strcmp(element, "ITEM"))
			{
				element = strtok_r(NULL, "\t", &context);
				scriptFullPath = expandPathIfNeeded(element);
				if (!scriptFullPath.empty())
				{
					m_menuItems.push_back(scriptFullPath);
					m_menuScripts.push_back(scriptFullPath);
				}
			}

			// Toolbar item (icon loading is host-side on macOS: the icon
			// path is kept as a string; HBITMAP stays null).
			else if (0 == strcmp(element, "TOOLBAR"))
			{
				tstring iconFullPath = _T("");
				element = strtok_r(NULL, "\t", &context);
				scriptFullPath = expandPathIfNeeded(element);

				char *iconPath = strtok_r(NULL, "\t", &context);
				if (iconPath && *iconPath)
				{
					iconFullPath = expandPathIfNeeded(iconPath);
				}
				if (!scriptFullPath.empty())
				{
					m_toolbarItems.push_back(std::pair<tstring, std::pair<HBITMAP, tstring> >(scriptFullPath, std::pair<HBITMAP, tstring>(nullptr, iconFullPath)));
				}
			}
			else if (0 == strcmp(element, "SETTING"))
			{
				element = strtok_r(NULL, "\t", &context);
				char *settingValue = strtok_r(NULL, "\t", &context);
				if (element && settingValue)
					m_settings.insert_or_assign(tstring(element), tstring(settingValue));
			}
		}

	}
	startupFile.close();
}

void ConfigFile::clearItems()
{
	m_menuItems.erase(m_menuItems.begin(), m_menuItems.end());
	m_menuScripts.erase(m_menuScripts.begin(), m_menuScripts.end());
	m_toolbarItems.erase(m_toolbarItems.begin(), m_toolbarItems.end());
}

tstring ConfigFile::expandPathIfNeeded(char *userPath) const
{
	// macOS: absolute paths start with '/'; anything else is relative to the
	// user scripts dir (shortenPathIfPossible strips that prefix+slash).
	tstring fullPath = _T("");
	if (userPath && *userPath)
	{
		if (userPath[0] == '/')
		{
			fullPath = userPath;
		}
		else
		{
			fullPath.append(m_userScriptsDir).append(_T("/")).append(userPath);
		}
	}
	return fullPath;
}

std::string ConfigFile::shortenPathIfPossible(tstring userPath)
{
	// Strip "<userScriptsDir>/" entirely so the stored relative form has no
	// leading slash (expandPathIfNeeded uses '/' to detect absolute paths).
	std::string userScriptsDir = m_userScriptsDir + "/";
	std::string fullPath = userPath;
	return (fullPath.find(userScriptsDir, 0) == 0) ? fullPath.replace(0, userScriptsDir.length(), "") : fullPath;
}

void ConfigFile::save()
{
	//just char(UTF8) as TCHAR is not working as expected, because stream is converted to char implicitly
	//see also https://www.codeproject.com/Articles/38242/Reading-UTF-with-C-streams

	std::ofstream startupFile(m_configFilename.c_str(), std::ios_base::out | std::ios_base::trunc);
	for(MenuItemsTD::iterator it = m_menuItems.begin(); it != m_menuItems.end(); ++it)
	{
		startupFile << "ITEM\t" << shortenPathIfPossible(*it) << "\n";
	}

	for(ToolbarItemsTD::iterator it = m_toolbarItems.begin(); it != m_toolbarItems.end(); ++it)
	{
		startupFile << "TOOLBAR\t" << shortenPathIfPossible(it->first) << "\t" << shortenPathIfPossible(it->second.second) << "\n";
	}

	for(SettingsTD::iterator it = m_settings.begin(); it != m_settings.end(); ++it)
	{
		startupFile << "SETTING\t" << (it->first) << "\t" << (it->second) << "\n";
	}

	startupFile.close();

}


void ConfigFile::addMenuItem(const tstring scriptPath)
{
	m_menuItems.push_back(scriptPath);
	m_menuScripts.push_back(scriptPath);
}

void ConfigFile::addToolbarItem(const tstring scriptPath, const tstring iconPath)
{
	// macOS: the host loads toolbar icons itself from a png filename hint.
	m_toolbarItems.push_back(std::pair<tstring, std::pair<HBITMAP, tstring> >(scriptPath, std::pair<HBITMAP, tstring>(nullptr, iconPath)));
}

void ConfigFile::setSetting(const tstring& settingName, const tstring settingValue)
{
	m_settings[settingName] = settingValue;
}

const tstring& ConfigFile::getSetting(const TCHAR *settingName)
{
	return m_settings[tstring(settingName)];
}

const tstring& ConfigFile::getMenuScript(idx_t index) const
{
	if (m_menuScripts.size() > index)
	{
		return m_menuScripts[index];
	}
	else
	{
		return m_emptyString;
	}
}
