/* integration.js
 Managed Software Center
 
 Created by Greg Neagle on 8/27/18.
 */

function changeAppearanceModeTo(theme) {
    document.documentElement.classList.add('appearance-transition')
    document.documentElement.setAttribute('data-theme', theme)
    window.setTimeout(function() {
                         document.documentElement.classList.remove('appearance-transition')
                      }, 1000)
}

// integration functions to be called from Swift

function b64DecodeUnicode(str) {
    return decodeURIComponent(Array.prototype.map.call(atob(str), function(c) {
        return '%' + ('00' + c.charCodeAt(0).toString(16)).slice(-2)
    }).join(''))
}

function setInnerHTMLforElementID(elementID, encodedData) {
    var theElement = document.getElementById(elementID);
    if (theElement != null) {
        var decodedData = b64DecodeUnicode(encodedData);
        theElement.innerHTML = decodedData;
    }
}

function setInnerTextforElementID(elementID, encodedData) {
    var theElement = document.getElementById(elementID);
    if (theElement != null) {
        var decodedData = b64DecodeUnicode(encodedData);
        theElement.innerText = decodedData;
    }
}
